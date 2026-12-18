import Foundation

@MainActor
func appModelTests() -> [AsyncAppTest] {
    [
        ("offline bootstrap reports the preserved published baseline and keeps the warning on reload", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.responseSettings = cachedBaselineSettings(error: nil)
            helper.bootstrapStatus = "baseline_cached_fallback"
            let model = makeTestModel(helper)
            model.bootstrapAndRefresh()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "Using a local published copy is not a successful GitHub connection")
            try expect(model.hasBaselineWarning, "The cached status must warn even when error detail is absent")
            try expect(model.statusMessage.contains("published data saved on this Mac"), "Explain which data remains in use")
            try expect(!model.statusMessage.contains("seed"), "A valid saved baseline must not be described as bundled data")
            try expectEqual(model.settings.baseline_commit, "published-169-commit", "Keep the helper's confirmed published commit")
            try expectEqual(model.settings.baseline_updated_at, "2026-09-07T11:52:06Z", "An unsuccessful network refresh cannot advance the known publication time")
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "Reloading an empty queue must not switch to a generic Ready status")
            try expect(model.statusMessage.contains("GitHub is currently unavailable"), "The connection limitation remains clear after reload")
        }),
        ("offline bootstrap keeps the existing review queue available", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review", "accepted"]))
            helper.responseSettings = cachedBaselineSettings()
            helper.bootstrapStatus = "baseline_cached_fallback"
            helper.listedBatches = [helper.detail.batch]
            let model = makeTestModel(helper)
            model.bootstrapAndRefresh()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.visibleCurrentRecords.map(\.id), [1, 2], "Offline baseline status cannot drop pending or accepted records")
            try expectEqual(model.selectedRecordID, 1, "The saved review remains immediately accessible")
            try expect(model.canAcceptSelectedRecord, "A cached baseline does not block local review")
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "Reloading an existing run preserves the offline warning")
            try expectEqual(model.currentBatchID, 7, "Reloading keeps the same review batch")
        }),
        ("review reload failure does not mislabel an offline cached baseline as ready", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.responseSettings = cachedBaselineSettings()
            helper.bootstrapStatus = "baseline_cached_fallback"
            helper.listError = AppTestFailure(message: "Review database temporarily unavailable")
            let model = makeTestModel(helper)
            model.bootstrapAndRefresh()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "Both limitations remain warnings about availability")
            try expect(model.statusMessage.contains("published data saved on this Mac"), "Keep the valid baseline description when review loading fails")
            try expect(model.statusMessage.contains("Loading review results failed"), "Report the independent queue-loading problem")
            try expect(!model.statusMessage.contains("Workspace ready"), "A failed read must not imply everything is ready")
            try expectEqual(model.settings.baseline_commit, "published-169-commit", "A read failure cannot replace the published provenance")
        }),
        ("import entry remains available before an API key is configured", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            let preferences = ModelTestPreferences()
            preferences.key = ""
            let model = AppModel(helper: helper, preferences: preferences.dependencies, terminateApplication: {})
            try expect(model.canOpenImportSheet, "Users can open the entry point to learn what setup is needed")
            try expect(!model.canStartImport, "Fetching still requires a saved key")
            model.requestImportSheet()
            model.manualURL = "https://eventstructure.com/work"
            try expect(model.isShowingImportSheet, "An unconfigured key must not make the import button silently do nothing")
            try expect(!model.canSubmitManualURL, "Opening the sheet cannot bypass API setup")
            model.submitURL()
            try expectEqual(helper.submitCalls, 0, "No helper request starts without a key")
        }),
        ("review guidance exposes mixed states and publish remains explicit", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review", "needs_review", "accepted", "failed"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            try expectEqual(model.reviewStatusValue, "2 to review · 1 accepted · 1 failed", "Accepted records must not hide work that still needs attention")
            try expectEqual(model.gitHubSyncActionTitle, "Publish 1…", "The action states how many accepted results will enter the preview")
            try expectEqual(model.acceptActionTitle, "Accept & Next", "Advance is promised only when another actionable result is visible")
            model.searchText = "work-0"
            try expectEqual(model.acceptActionTitle, "Accept", "A hidden next result must not be promised")
            helper.detail = modelBatch(["accepted"])
            installBatch(helper.detail, in: model)
            try expect(model.reviewGuidance.contains("Publish"), "Finishing review still requires publication")
        }),
        ("next review crosses filters without accepting or changing records", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review", "accepted", "failed", "ready_for_review"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.reviewFilter = .accepted
            model.searchText = "work-1"
            try expect(model.canSelectNextPendingRecord, "A filtered accepted record can continue reviewing")
            model.selectNextPendingRecord()
            try expectEqual(model.reviewFilter, .pending, "Make the destination review context visible")
            try expectEqual(model.searchText, "", "A prior search cannot hide the destination")
            try expectEqual(model.selectedRecordID, 4, "Move forward from the selected artwork and skip failures")
            model.selectNextPendingRecord()
            try expectEqual(model.selectedRecordID, 1, "Wrap at the end of the queue")
            try expectEqual(helper.acceptedIDs, [], "Navigation is read-only")
        }),
        ("stage updates preserve numeric progress and clear after import", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"], mode: "incremental"))
            helper.holdSync = true
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { helper.syncContinuation != nil }
            guard let numeric = HelperProgress(stderrLine: Data("PROGRESS 1/7 https://eventstructure.com/completed".utf8)),
                  let stage = HelperProgress(stderrLine: Data("STAGE validating_record https://eventstructure.com/current".utf8)) else {
                throw AppTestFailure(message: "Expected valid progress fixtures")
            }
            helper.syncProgressHandler?(numeric)
            try await waitForModel { model.syncProgress?.completed == 1 }
            helper.syncProgressHandler?(stage)
            try await waitForModel { model.syncStage == "validating_record" }
            try expectEqual(model.syncProgress, SyncProgress(completed: 1, total: 7), "A stage-only event must not reset the counter")
            try expectEqual(model.syncCurrentURL, "https://eventstructure.com/current", "Show the currently processed URL")
            try expectEqual(model.busyStatusMessage, "Checking artwork details… 2 of 7", "Explain both the phase and position")
            helper.completeSync()
            try await waitForModel { !model.isBusy }
            try expectNil(model.syncProgress, "Clear the completed counter")
            try expectNil(model.syncStage, "A finished run cannot retain a busy stage")
            try expectEqual(model.syncCurrentURL, "", "Clear the finished URL")
        }),
        ("authentication failure appears before recovery and survives an empty batch list", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.authenticationFailed("OpenAI authentication failed. Check Settings.")
            helper.holdList = true
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { helper.listContinuation != nil }
            try expectEqual(model.statusTone, .error, "The failure is visible before recovery finishes")
            try expect(model.hasAuthenticationError, "The main banner exposes an explicit rejected-key state")
            try expect(!model.hasVerifiedOpenAIKey, "A rejected saved key cannot appear verified")
            try expectEqual(model.keyValidationTone, .error, "Settings also reports the rejection")
            helper.completeList()
            try await waitForModel { !model.isBusy }
            try expect(model.openAIAccessErrorMessage.contains("Check Settings"), "An empty review queue cannot erase the authentication diagnosis")
            try expectEqual(model.statusTone, .error, "Never replace preflight failure with import success")
        }),
        ("model permission failure does not mark the key as invalid", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.permissionDenied("The selected model is not available to this project.")
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(!model.hasAuthenticationError, "HTTP 403/model permission is different from a rejected key")
            try expect(model.openAIAccessErrorTitle.contains("permission"), "Explain the actual permission problem")
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.keyValidationTone, .success, "GET models can verify account access")
            try expect(model.openAIAccessErrorTitle.contains("permission"), "Account access cannot clear a known model permission failure")
            try expectEqual(model.statusTone, .error, "Account access alone cannot resolve a model permission error")
        }),
        ("checking the saved key clears its recovered authentication status before reopening import", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.authenticationFailed("OpenAI authentication failed. Check Settings.")
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .error, "Establish a visible authentication failure")
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expect(!model.hasAuthenticationError, "Successful saved-key validation resolves the old authentication diagnosis")
            try expectEqual(model.statusTone, .success, "The global import status must recover with the key status")
            try expect(model.statusMessage.contains("account access checked"), "Explain why the import can be retried")
            try expect(model.saveSettings(), "Done with unchanged settings succeeds")
            model.requestImportSheet()
            try expect(model.isShowingImportSheet, "The user can reopen the import flow")
            try expectEqual(model.statusTone, .success, "Unchanged Done must not resurrect the stale red authentication message")
        }),
        ("successful account check preserves unrelated errors and errors belonging to a different saved key", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.authenticationFailed("OpenAI authentication failed. Check Settings.")
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            let originalError = model.statusMessage
            model.settingsDraftOpenAIKey = "different-offline-draft"
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusMessage, originalError, "Verifying a different unsaved key cannot resolve the saved key's diagnosis")
            try expect(model.hasAuthenticationError, "The saved key remains rejected")
            model.revertSettings()
            model.statusMessage = "The GitHub review database could not be loaded."
            model.statusTone = .error
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expect(!model.hasAuthenticationError, "The saved key itself is now verified")
            try expectEqual(model.statusMessage, "The GitHub review database could not be loaded.", "Account recovery cannot erase a different failure")
            try expectEqual(model.statusTone, .error, "Unrelated error severity remains unchanged")
        }),
        ("network preflight failure remains a connectivity problem", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.preflightFailed("OpenAI could not be reached. Check the connection and retry.")
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .error, "A blocked preflight is an error")
            try expect(!model.hasAuthenticationError, "A network failure cannot establish that the API key is invalid")
            try expect(model.openAIAccessErrorTitle.contains("access check"), "Keep the network diagnosis separate")
        }),
        ("checking a draft key does not save it or verify the different saved key", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            let model = makeTestModel(helper)
            model.settingsDraftOpenAIKey = "offline-draft-key"
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.validationKeys, ["offline-draft-key"], "Check exactly the current draft value")
            try expectEqual(model.savedOpenAIKey, "offline-test-key", "Validation never saves the draft")
            try expectEqual(model.keyValidationTone, .success, "A valid check may verify the draft's account access")
            try expect(!model.hasVerifiedOpenAIKey, "The saved key remains unchecked when a different draft was checked")
            try expect(model.keyValidationMessage.contains("model"), "Do not claim every model permission was verified")
        }),
        ("editing a draft invalidates an in-flight key check result", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.holdValidation = true
            let model = makeTestModel(helper)
            model.checkOpenAIKey()
            try await waitForModel { helper.validationContinuation != nil }
            model.settingsDraftOpenAIKey = "replacement-offline-key"
            helper.completeValidation()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.keyValidationTone, .neutral, "An old response cannot verify a changed draft")
            try expectEqual(model.keyValidationMessage, "", "Clear stale validation text immediately")
            try expect(!model.hasVerifiedOpenAIKey, "The old check cannot leave a green saved-key status")
        }),
        ("a valid saved-key check verifies account access until the draft changes", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            let model = makeTestModel(helper)
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expect(model.hasVerifiedOpenAIKey, "Only a successful explicit check verifies the saved key")
            model.settingsDraftOpenAIKey = "new-unchecked-draft"
            try expect(!model.hasVerifiedOpenAIKey && model.keyValidationTone == .neutral, "Changing the draft invalidates verification")
        }),
        ("an unverified restricted or disconnected check does not turn green or reject the key", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.validationResponse = OpenAIKeyValidationResponse(status: "unverified", message: "This restricted key cannot list models. Import checks model access separately.", reason: "restricted_key")
            let model = makeTestModel(helper)
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.keyValidationTone, .warning, "Restricted account checks remain unverified")
            try expect(!model.hasVerifiedOpenAIKey && !model.hasAuthenticationError, "Unverified is neither valid nor rejected")
        }),
        ("saving a replacement key clears the old rejection without claiming verification", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.syncError = HelperClientError.authenticationFailed("Saved key rejected")
            let preferences = ModelTestPreferences()
            let model = AppModel(helper: helper, preferences: preferences.dependencies, terminateApplication: {})
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(model.hasAuthenticationError, "Establish the rejected-key state")
            model.settingsDraftOpenAIKey = "replacement-offline-key"
            try expect(model.saveSettings(), "The new key is saved through the injected preferences")
            try await waitForModel { !model.isBusy }
            try expect(!model.hasAuthenticationError && model.openAIAccessErrorMessage.isEmpty, "Clear the diagnosis belonging to the old saved key")
            try expectEqual(model.keyValidationTone, .neutral, "Saving alone must not appear verified")
            try expect(!model.hasVerifiedOpenAIKey, "A replacement key still needs an explicit account check")
        }),
        ("legacy authentication failures are read-only and can retry the original record", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"], errorCode: "openai_authentication_failed"))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            try expect(model.canRetrySelectedRecord, "Old needs_review authentication failures remain recoverable")
            try expect(!model.canAcceptSelectedRecord && !model.canEditSelectedRecord, "Do not accept an unvalidated authentication failure")
            helper.detail = modelBatch(["ready_for_review"])
            model.retrySelectedRecord()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.retryIDs, [1], "Retry preserves the original record identity")
        }),
        ("search and status filters never leave a hidden record actionable", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review", "accepted", "failed"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.reviewFilter = .failed
            try expectEqual(model.filteredCurrentRecords.map(\.id), [3], "Only failed rows match the filter")
            try expectEqual(model.selectedRecordID, 3, "Selection follows a visible row")
            model.searchText = "no matching artwork"
            try expectNil(model.selectedRecord, "An empty search result has no selected record")
            model.selectedRecordID = 1
            model.confirmDeleteSelectedRecord()
            try expect(!model.isBusy, "A stale hidden selection cannot start a delete")
            try expect(!model.canDeleteSelectedRecord, "Delete must be disabled for hidden selections")
            model.searchText = "WORK-2"
            try expectEqual(model.selectedRecord?.id, 3, "Search matches URLs without case sensitivity")
        }),
        ("accept advances to the next visible unreviewed result", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review", "failed", "needs_review", "accepted"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            helper.detail = modelBatch(["accepted", "failed", "needs_review", "accepted"])
            model.acceptSelectedRecord()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.acceptedIDs, [1], "Accept the selected result")
            try expectEqual(model.selectedRecord?.id, 3, "Skip failures and already-accepted rows when advancing")
        }),
        ("batch switching refreshes records and resets stale selection and filters", {
            let original = modelBatch(["failed"])
            let next = modelBatch(["ready_for_review"], batchID: 8, firstRecordID: 50)
            let helper = ModelTestHelper(detail: original)
            helper.detailsByID = [7: original, 8: next]
            helper.listedBatches = [next.batch, original.batch]
            let model = makeTestModel(helper)
            installBatch(original, in: model)
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.availableBatches.map(\.id), [8, 7], "Keep all review batches discoverable")
            model.searchText = "work"
            model.reviewFilter = .failed
            model.currentApplyPreview = modelPreview(willPush: true)
            model.selectBatch(id: 8)
            try await waitForModel { !model.isBusy }
            try expectEqual(model.currentBatchID, 8, "Load the chosen batch")
            try expectEqual(model.selectedRecord?.id, 50, "Select a record belonging to the new batch")
            try expectEqual(model.searchText, "", "A prior batch's search should not hide the new run")
            try expectEqual(model.reviewFilter, .all, "Show the full chosen batch")
            try expectNil(model.currentApplyPreview, "A preview from another batch cannot survive switching")
        }),
        ("record field access preserves explicit empty corrections and unknown baselines", {
            let record = modelBatch(["needs_review"], effectiveFields: ["title": "Corrected", "description_en": ""], baselineFields: ["description_en": "Earlier description"], baselineAvailable: true).records[0]
            try expectEqual(record.value(for: .title), "Corrected", "Editor uses the helper's merged effective fields")
            try expectEqual(record.value(for: .descriptionEN), "", "An explicit cleared value must not fall back")
            try expectEqual(record.baselineValue(for: .descriptionEN), "Earlier description", "Keep the baseline comparison separate")
            try expectNil(modelBatch(["needs_review"]).records[0].baselineValue(for: .title), "An unavailable baseline must remain unknown")
        }),
        ("editor sends only changed fields and requires the result to be reviewed again", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"], effectiveFields: ["credits": "Earlier credit"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            try expect(!model.canSaveRecordEdits, "Opening an unchanged draft is not a saveable edit")
            let description = "First paragraph.\n\n第二段。"
            model.recordEditorValues["credits"] = ""
            model.recordEditorValues["description_en"] = description
            helper.detail = modelBatch(["needs_review"], effectiveFields: ["credits": "", "description_en": description])
            model.saveRecordEdits()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.updatedFields, [["credits": "", "description_en": description]], "Send only the changed values, preserving explicit clears and paragraph breaks")
            try expectEqual(model.selectedRecord?.status, "needs_review", "Saving corrections revokes acceptance")
            try expect(!model.isShowingRecordEditor, "Close the sheet only after a successful save")
            try expectNil(model.currentApplyPreview, "A correction invalidates the old publish preview")
        }),
        ("editor keeps identical image lists together", {
            let links = "https://cdn.example.com/a_2000.jpg\nhttps://cdn.example.com/b_2000.jpg"
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"], effectiveFields: ["title": "Work 0", "images": links, "high_res_images": links]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            try expect(model.recordEditorImagesLinked, "The scraper's identical lists open as one field")
            model.setRecordEditorValue("https://cdn.example.com/a_2000.jpg", for: .images)
            try expectEqual(model.recordEditorValues["high_res_images"], "https://cdn.example.com/a_2000.jpg", "Removing an image removes it from both lists")
            model.saveRecordEdits()
            try await waitForModel { !model.isBusy }
            try expectEqual(
                helper.updatedFields,
                [["images": "https://cdn.example.com/a_2000.jpg", "high_res_images": "https://cdn.example.com/a_2000.jpg"]],
                "Both lists are saved"
            )
        }),
        ("editor keeps different image lists apart", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"], effectiveFields: [
                "title": "Work 0", "images": "https://cdn.example.com/a_2000.jpg", "high_res_images": "https://cdn.example.com/a_5000.jpg",
            ]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            try expect(!model.recordEditorImagesLinked, "Different lists stay two fields")
            model.setRecordEditorValue("", for: .images)
            try expectEqual(model.recordEditorValues["high_res_images"], "https://cdn.example.com/a_5000.jpg", "The other list is untouched")
        }),
        ("open editor blocks menu mutations and batch changes without losing the draft", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            model.recordEditorValues["title"] = "Unsaved correction"
            model.manualURL = "https://eventstructure.com/work"
            model.startSync()
            model.submitURL()
            model.acceptSelectedRecord()
            model.confirmDiscardCurrentRun()
            model.selectBatch(id: 8)
            model.refreshFromUI()
            model.requestImportSheet()
            try expect(!model.isBusy && !model.isShowingImportSheet, "No conflicting operation or sheet may open")
            try expectEqual(helper.submitCalls + helper.syncCalls + helper.listCalls + helper.acceptedIDs.count, 0, "Every menu entry respects the editor gate")
            try expectEqual(model.currentBatchID, 7, "The editing record's batch stays selected")
            try expectEqual(model.recordEditorValues["title"], "Unsaved correction", "Keep the draft intact")
        }),
        ("save failure leaves corrections open for retry", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"]))
            helper.updateError = AppTestFailure(message: "Workspace is busy")
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            model.recordEditorValues["title"] = "Preserve this correction"
            model.saveRecordEdits()
            try await waitForModel { !model.isBusy }
            try expect(model.isShowingRecordEditor, "A failed save must keep the sheet open")
            try expectEqual(model.recordEditorValues["title"], "Preserve this correction", "A save error cannot erase the draft")
            try expect(!model.recordEditorError.isEmpty, "Show the save failure inline")
            try expect(model.canSaveRecordEdits, "The unchanged draft can be retried")
        }),
        ("editor rejects blank titles and invalid changed media URLs", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.beginEditingSelectedRecord()
            model.recordEditorValues["title"] = "  "
            try expect(!model.canSaveRecordEdits, "Titles must retain a nonempty value")
            model.recordEditorValues["title"] = "Valid title"
            model.recordEditorValues["images"] = "file:///tmp/local-image.jpg"
            model.saveRecordEdits()
            try expectEqual(helper.updatedFields.count, 0, "Invalid URLs must not reach the helper")
            try expect(!model.recordEditorError.isEmpty, "Explain the invalid field inline")
            model.recordEditorValues["images"] = "https://example.com/a.jpg\nhttps://example.com/a.jpg"
            try expect(model.canSaveRecordEdits, "Valid repeated image URLs preserve their intended order")
        }),
        ("manual URL validation is shared by button and direct submission", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review"]))
            let model = makeTestModel(helper)
            for invalid in ["https://example.com/work", "file:///tmp/work", "https://eventstructure.com/", "https://eventstructure.com.evil.example/work", "https://user@eventstructure.com/work"] {
                model.manualURL = invalid
                try expect(!model.canSubmitManualURL && model.manualURLValidationMessage != nil, "Reject unsupported artwork URL: \(invalid)")
                model.submitURL()
            }
            try expectEqual(helper.submitCalls, 0, "Direct command submission must use the same validation as the button")
            model.manualURL = "  https://www.eventstructure.com/foam-wave  "
            try expect(model.canSubmitManualURL, "Allow a full artwork URL with surrounding whitespace")
        }),
        ("import and publish sheets only allow their own confirmation action", {
            let helper = ModelTestHelper(detail: modelBatch(["needs_review", "accepted"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.manualURL = "https://eventstructure.com/work"
            model.requestImportSheet()
            try expect(model.canSubmitManualURL, "The Import sheet must allow its own valid submit")
            model.acceptSelectedRecord()
            model.confirmApply()
            model.selectBatch(id: 8)
            try expect(!model.isBusy && !model.canDeleteSelectedRecord && !model.canRequestGitHubSync, "Other review mutations are blocked while importing a URL")
            model.cancelImportSheet()
            model.currentApplyPreview = modelPreview(willPush: true)
            model.isShowingApplyConfirmation = true
            try expect(model.canConfirmGitHubSync, "The Publish sheet must allow its own confirmation")
            model.submitURL()
            model.acceptSelectedRecord()
            model.confirmDeleteSelectedRecord()
            try expectEqual(helper.submitCalls + helper.acceptedIDs.count, 0, "Keyboard and direct mutation entrypoints honor the Publish modal")
            try expect(!model.isBusy, "No conflicting action starts behind the Publish sheet")
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.applyCalls, 1, "Only the explicit Publish confirmation starts an apply")
        }),
        ("cancelled import discovers its saved batch while keeping earlier runs reachable", {
            let original = modelBatch(["accepted"])
            let partial = modelBatch(["needs_review"], mode: "incremental", batchID: 8, firstRecordID: 80)
            let helper = ModelTestHelper(detail: original)
            helper.holdSubmit = true
            helper.listedBatches = [partial.batch, original.batch]
            helper.detailsByID = [7: original, 8: partial]
            let model = makeTestModel(helper)
            installBatch(original, in: model)
            model.manualURL = "https://eventstructure.com/work"
            model.submitURL()
            try await waitForModel { helper.submitContinuation != nil }
            model.cancelCurrentImport()
            helper.completeCancellation()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.availableBatches.map(\.id), [8, 7], "Cancelled partial results and older runs stay in the picker")
            try expectEqual(model.currentBatchID, 8, "Show the saved interrupted run")
            try expectEqual(model.selectedRecord?.id, 80, "Partial records are available for review")
        }),
        ("manual import reports persisted extraction failure", {
            let helper = ModelTestHelper(detail: modelBatch(["failed"]))
            let model = makeTestModel(helper)
            model.manualURL = "https://eventstructure.com/failed-work"
            model.submitURL()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .error, "A failed record must not show a green import success")
            try expect(model.statusMessage.contains("AI request failed"), "The actual extraction failure should be visible")
            try expectEqual(model.selectedRecord?.status, "failed", "The failed record remains available for retry")
        }),
        ("site sync distinguishes all-failed and mixed results", {
            let helper = ModelTestHelper(detail: modelBatch(["failed", "failed"], mode: "incremental"))
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .error, "All-failed site sync must be an error")
            helper.detail = modelBatch(["ready_for_review", "needs_review", "failed"], mode: "incremental")
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "Mixed site sync should show partial success")
            try expect(model.statusMessage.contains("2 results") && model.statusMessage.contains("1 failed"), "Show both reviewable and failed counts")
        }),
        ("empty site sync reports no new results", {
            let model = makeTestModel(ModelTestHelper(detail: modelBatch([], mode: "incremental")))
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .info, "An empty sync is informational")
            try expect(model.statusMessage.contains("No artwork changes to review"), "Explain the absence of reviewable changes without claiming discovery returned no URLs")
            try expect(model.hasCompletedEmptySiteCheck, "Expose a completed empty check independently of informational status tone")
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "Read-only reload preserves the confirmed empty check")
            model.checkOpenAIKey()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "Checking settings does not erase the last site-check outcome")
        }),
        ("a processed unchanged URL produces a completed check without claiming no URLs were found", {
            let helper = ModelTestHelper(detail: modelBatch([], mode: "incremental"))
            helper.syncProcessedCount = 1
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "A check that processed an unchanged page still completes with an empty review queue")
            try expectEqual(model.currentBatchDetail?.total_records, 0, "Unchanged pages do not create review rows")
            try expectEqual(model.statusTone, .info, "No reviewable change is informational")
            try expectEqual(model.statusMessage, "No artwork changes to review. Use Import URL to inspect a specific artwork.", "Describe the review outcome, not the number of discovered URLs")
        }),
        ("a failed new preflight cannot reuse an older empty site-check outcome", {
            let helper = ModelTestHelper(detail: modelBatch([], mode: "incremental"))
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "Establish a completed empty check")
            helper.syncError = HelperClientError.authenticationFailed("Check the API key in Settings.")
            model.startSync()
            try expect(!model.hasCompletedEmptySiteCheck, "Starting another site check invalidates the previous completion immediately")
            try await waitForModel { !model.isBusy }
            try expectEqual(model.currentBatchID, 7, "An older batch can remain selected after preflight fails")
            try expect(!model.hasCompletedEmptySiteCheck, "An old empty batch is not evidence that the failed check found no updates")
            try expectEqual(model.statusTone, .error, "Preserve the actual failure")
        }),
        ("a cancelled new check cannot reuse an older empty site-check outcome", {
            let helper = ModelTestHelper(detail: modelBatch([], mode: "incremental"))
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "Establish a completed empty check")
            helper.syncError = HelperClientError.cancelled
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.currentBatchID, 7, "Cancellation may leave the prior empty batch visible")
            try expect(!model.hasCompletedEmptySiteCheck, "Cancellation cannot appear as a successful update check")
        }),
        ("empty site-check completion belongs only to its original batch", {
            let helper = ModelTestHelper(detail: modelBatch([], mode: "incremental"))
            let model = makeTestModel(helper)
            model.startSync()
            try await waitForModel { !model.isBusy }
            try expect(model.hasCompletedEmptySiteCheck, "Establish a completed empty check")
            installBatch(modelBatch([], mode: "incremental", batchID: 8), in: model)
            try expect(!model.hasCompletedEmptySiteCheck, "Another empty batch does not inherit a known check's completion")
        }),
        ("exclusive action gate prevents overlapping helper mutations", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review"]))
            helper.holdSubmit = true
            let model = makeTestModel(helper)
            model.manualURL = "https://eventstructure.com/work"
            model.submitURL()
            try await waitForModel { helper.submitContinuation != nil }
            model.submitURL()
            model.startSync()
            model.refreshFromUI()
            try expectEqual(helper.submitCalls, 1, "Only the original import may start")
            try expectEqual(helper.syncCalls, 0, "A site sync cannot overlap the import")
            try expectEqual(helper.listCalls, 0, "Reload must respect the same gate")
            helper.completeSubmit()
            try await waitForModel { !model.isBusy }
        }),
        ("cancellation holds the operation gate until the helper exits", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review"]))
            helper.holdSubmit = true
            let model = makeTestModel(helper)
            model.manualURL = "https://eventstructure.com/work"
            model.submitURL()
            try await waitForModel { helper.submitContinuation != nil }
            model.cancelCurrentImport()
            try expect(model.isCancellingImport && model.isBusy, "Requesting cancellation cannot unlock the workspace early")
            model.startSync()
            try expectEqual(helper.syncCalls, 0, "The next operation waits for actual termination")
            helper.completeCancellation()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .info, "User cancellation is not a generic action failure")
            try expect(!model.isCancellingImport, "Cancellation state resets after termination")
        }),
        ("idle quit terminates immediately and only once", {
            var terminations = 0
            let model = makeTestModel(ModelTestHelper(detail: modelBatch([])), terminateApplication: { terminations += 1 })
            model.quitApplication()
            model.quitApplication()
            try expectEqual(terminations, 1, "Repeated Quit commands must not enqueue duplicate termination")
            try expect(model.shouldTerminateApplication(), "An idle app permits system termination")
        }),
        ("quit cancels an import and waits for confirmed process termination", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review"]))
            helper.holdSubmit = true
            var terminations = 0
            let model = makeTestModel(helper, terminateApplication: { terminations += 1 })
            model.manualURL = "https://eventstructure.com/work"
            model.submitURL()
            try await waitForModel { helper.submitContinuation != nil }
            try expect(!model.shouldTerminateApplication(), "A Dock/system Quit must defer while importing")
            try expectEqual(terminations, 0, "Do not terminate before the subprocess stops")
            try expect(model.isCancellingImport, "Quit should request import cancellation")
            helper.completeCancellation()
            try await waitForModel { !model.isBusy }
            try expectEqual(terminations, 1, "Terminate once the helper confirms it has stopped")
            try expect(model.shouldTerminateApplication(), "The queued termination may now proceed")
        }),
        ("quit requested before helper registration still cancels the import", {
            let helper = ModelTestHelper(detail: modelBatch(["ready_for_review"]))
            helper.holdSubmit = true
            var terminations = 0
            let model = makeTestModel(helper, terminateApplication: { terminations += 1 })
            model.manualURL = "https://eventstructure.com/work"
            model.submitURL()
            model.quitApplication()
            try await waitForModel { model.isCancellingImport }
            try expectEqual(terminations, 0, "The scheduling gap must not terminate the app early")
            helper.completeCancellation()
            try await waitForModel { !model.isBusy }
            try expectEqual(terminations, 1, "The deferred cancellation eventually allows termination")
        }),
        ("quit waits for publication without cancelling it", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            helper.holdApply = true
            var terminations = 0
            let model = makeTestModel(helper, terminateApplication: { terminations += 1 })
            installBatch(helper.detail, in: model)
            model.confirmApply()
            try await waitForModel { helper.applyContinuation != nil }
            model.quitApplication()
            try expectEqual(helper.cancelCalls, 0, "Quit must not cancel an in-flight publication")
            try expectEqual(terminations, 0, "Keep the app alive until publish reconciliation finishes")
            try expect(model.busyStatusMessage?.contains("Finishing publication") == true, "Explain why Quit is waiting")
            helper.completeApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(terminations, 1, "Terminate after the complete apply and refresh operation")
            try expectEqual(helper.listCalls, 1, "Publication's follow-up refresh is allowed to finish")
        }),
        ("quit waits for other workspace operations to finish", {
            let helper = ModelTestHelper(detail: modelBatch([]))
            helper.holdList = true
            var terminations = 0
            let model = makeTestModel(helper, terminateApplication: { terminations += 1 })
            model.refreshFromUI()
            try await waitForModel { helper.listContinuation != nil }
            model.quitApplication()
            try expectEqual(helper.cancelCalls, 0, "Read and maintenance operations are allowed to finish")
            try expectEqual(terminations, 0, "The app remains alive while a workspace operation runs")
            helper.completeList()
            try await waitForModel { !model.isBusy }
            try expectEqual(terminations, 1, "Terminate after the operation completes")
            model.refreshFromUI()
            try expectEqual(helper.listCalls, 1, "No new operation may start after Quit is queued")
        }),
        ("failed Git preview is rechecked after configuration is fixed", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            helper.previews = [modelPreview(willPush: false), modelPreview(willPush: true)]
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.requestApply()
            try await waitForModel { !model.isBusy }
            try expectNil(model.currentApplyPreview, "A failed preview must not become a sticky cache entry")
            try expect(!model.isShowingApplyConfirmation, "Failed preflight must not open the push confirmation")
            model.requestApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.previewCalls, 2, "Retry must query the updated Git configuration")
            try expect(model.isShowingApplyConfirmation, "The corrected configuration can proceed to review")
        }),
        ("successful Git preview is also rechecked on the next attempt", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            helper.previews = [modelPreview(willPush: true), modelPreview(willPush: false)]
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.requestApply()
            try await waitForModel { !model.isBusy }
            model.isShowingApplyConfirmation = false
            model.requestApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.previewCalls, 2, "External branch changes invalidate a previous success too")
            try expectNil(model.currentApplyPreview, "Stale publish eligibility is cleared")
        }),
        ("push success survives a subsequent results refresh failure", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            helper.listError = AppTestFailure(message: "Review database unavailable")
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.applyCalls, 1, "The push happens exactly once")
            try expectEqual(model.statusTone, .warning, "A refresh failure is a warning after confirmed publication")
            try expect(model.statusMessage.contains("Published 1 artwork to GitHub"), "Lead with the confirmed publication outcome")
            try expectEqual(model.lastPublication?.commitSHA, "verified-sha", "Retain the full confirmed commit for the receipt link even when refresh fails")
            try expect(!model.hasCurrentRun, "Published review rows are cleared")
        }),
        ("push cleanup warning retains the confirmed commit", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            helper.applyWarning = "Published successfully, but local cleanup needs attention."
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .warning, "A helper cleanup warning must remain visible")
            try expect(model.statusMessage.contains("Published 1 artwork") && model.statusMessage.contains("local cleanup"), "Report confirmed publication and the remaining cleanup work together")
            try expectEqual(model.lastPublication?.commitSHA, "verified-sha", "Keep the exact commit outside the main status sentence")
            try expect(model.lastPublication?.nextStep.contains("local cleanup") == true, "A confirmed push with unfinished cleanup must not claim the entire import is complete")
        }),
        ("publication receipt survives read-only refresh but cannot become a later import result", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.lastPublication?.publishedCount, 1, "Keep the confirmed outcome for the completion state")
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.lastPublication?.commitSHA, "verified-sha", "A read-only refresh cannot erase the receipt")
            helper.detail = modelBatch([], mode: "incremental")
            model.startSync()
            try expectNil(model.lastPublication, "Starting a new check clears the prior completion state immediately")
            try await waitForModel { !model.isBusy }
            try expectNil(model.lastPublication, "An empty new check must not show the previous publication as its result")
        }),
        ("unknown remaining count does not imply the review queue is empty", {
            let receipt = PublicationSummary(publishedCount: 1, newCount: 1, updatedCount: 0,
                                             remainingCount: nil, needsLocalCleanup: false,
                                             commitSHA: "verified-sha", commitURL: nil)
            try expect(receipt.nextStep.contains("Reload results"), "Legacy or incomplete receipts require a queue check")
            try expect(!receipt.nextStep.contains("complete"), "Unknown cannot stand in for zero remaining")
        }),
        ("partial publication keeps failed and unreviewed rows in the same run", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted", "failed", "needs_review"], mode: "incremental"))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            helper.detail = modelBatch(["failed", "needs_review"], mode: "incremental", firstRecordID: 2)
            helper.remainingAfterApply = 2
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.currentBatchID, 7, "Continue reviewing the original batch")
            try expectEqual(model.visibleCurrentRecords.map(\.id), [2, 3], "Keep the original IDs of unpublished records")
            try expectEqual(model.selectedRecord?.status, "failed", "The failed result remains directly retryable")
            try expect(model.statusMessage.contains("2 results remain for review"), "Do not imply the whole batch was published")
            try expectEqual(model.lastPublication?.publishedCount, 1, "The published count comes from the helper receipt")
            try expectEqual(model.lastPublication?.remainingCount, 2, "The receipt records the unpublished portion separately")
            try expectEqual(model.lastPublication?.newCount, 1, "Keep verified new/updated counts for the completed state")
            try expectNil(model.currentApplyPreview, "The old acceptance preview is no longer valid")
        }),
        ("partial publication remains recoverable after cleanup and refresh warnings", {
            let helper = ModelTestHelper(detail: modelBatch(["accepted", "failed"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            helper.detail = modelBatch(["failed"], firstRecordID: 2)
            helper.remainingAfterApply = 1
            helper.applyWarning = "Local cleanup needs attention."
            helper.listError = AppTestFailure(message: "Review database unavailable")
            model.confirmApply()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.currentBatchID, 7, "Keep the batch address for Reload Results")
            try expectNil(model.currentBatchDetail, "Do not leave published acceptance rows visible after refresh failure")
            try expectEqual(model.statusTone, .warning, "Publication remains a confirmed success with follow-up warnings")
            try expect(model.statusMessage.contains("Published 1 artwork") && model.statusMessage.contains("Local cleanup"), "Retain both confirmed publication and cleanup details")
            try expectEqual(model.lastPublication?.commitSHA, "verified-sha", "A failed refresh must not erase the publish receipt")
            helper.listError = nil
            model.refreshFromUI()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.selectedRecord?.id, 2, "Reload restores the original remaining record")
        }),
        ("retry reloads the same failed record without starting a new batch", {
            let helper = ModelTestHelper(detail: modelBatch(["failed"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            helper.detail = modelBatch(["ready_for_review"])
            model.retrySelectedRecord()
            try await waitForModel { !model.isBusy }
            try expectEqual(helper.retryIDs, [1], "Retry must target the selected record")
            try expectEqual(helper.submitCalls, 0, "Retry must not create a separate manual import")
            try expectEqual(model.currentBatchID, 7, "Keep the current batch")
            try expectEqual(model.selectedRecord?.status, "ready_for_review", "Reload the revised record for review")
            try expectEqual(model.statusTone, .success, "A successful retry is clearly reported")
        }),
        ("a repeated extraction failure stays an error after retry", {
            let helper = ModelTestHelper(detail: modelBatch(["failed"]))
            let model = makeTestModel(helper)
            installBatch(helper.detail, in: model)
            model.retrySelectedRecord()
            try await waitForModel { !model.isBusy }
            try expectEqual(model.statusTone, .error, "Retry transport success does not imply successful extraction")
            try expect(model.canRetrySelectedRecord, "A failed retry remains retryable")
        }),
    ]
}

@MainActor
private func waitForModel(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(3)
    while !condition() {
        if Date() >= deadline { throw AppTestFailure(message: "Timed out waiting for model operation") }
        try await Task.sleep(nanoseconds: 1_000_000)
    }
}

@MainActor
private func makeTestModel(_ helper: ModelTestHelper, terminateApplication: @escaping @MainActor () -> Void = { preconditionFailure("Unexpected app termination") }) -> AppModel {
    let selection = OpenAIModelSelection(preset: .gpt6Luna, customModel: "")
    let preferences = AppModelPreferences(
        loadKey: { .found("offline-test-key") },
        saveKey: { _ in throw AppTestFailure(message: "Unexpected preferences write") },
        deleteKey: { throw AppTestFailure(message: "Unexpected preferences deletion") },
        loadModel: { selection },
        saveModel: { _ in }
    )
    return AppModel(helper: helper, preferences: preferences, terminateApplication: terminateApplication)
}

@MainActor
private func installBatch(_ detail: BatchDetailResponse, in model: AppModel) {
    model.currentBatchID = detail.batch.id
    model.currentBatchDetail = detail
    model.selectedRecordID = detail.records.first?.id
}

private func modelBatch(_ statuses: [String], mode: String = "manual", batchID: Int = 7, firstRecordID: Int = 1, effectiveFields: [String: String]? = nil, baselineFields: [String: String]? = nil, baselineAvailable: Bool? = nil, errorCode: String? = nil) -> BatchDetailResponse {
    let records = statuses.enumerated().map { index, status in
        ProposedRecord(
            id: index + firstRecordID, batch_id: batchID, url: "https://eventstructure.com/work-\(index)", slug: "work-\(index)",
            status: status, page_type: "artwork", confidence: 0.9, is_update: false,
            title: "Work \(index)", title_cn: "", year: "", type: "", materials: "", size: "", duration: "", credits: "",
            description_en: "", description_cn: "", video_link: "", images: [], high_res_images: [],
            error_message: status == "failed" ? "AI request failed" : nil,
            baseline_fields: baselineFields, effective_fields: effectiveFields, baseline_available: baselineAvailable, error_code: errorCode
        )
    }
    let accepted = statuses.filter { $0 == "accepted" }.count
    let failed = statuses.filter { $0 == "failed" }.count
    let deleted = statuses.filter { $0 == "rejected" }.count
    let pending = statuses.count - accepted - failed - deleted
    return BatchDetailResponse(
        batch: BatchSummary(id: batchID, mode: mode, status: "reviewing", total_records: records.count, accepted_records: accepted, ready_records: pending, last_error: ""),
        records: records, total_records: records.count, accepted_count: accepted, deleted_count: deleted,
        failed_count: failed, syncable_count: accepted, pending_count: pending
    )
}

private func modelPreview(willPush: Bool) -> ApplyPreview {
    ApplyPreview(batch_id: 7, accepted_count: 1, new_count: 1, updated_count: 0,
                 target_files: ["aaajiao_works.json"], will_push: willPush,
                 error_message: willPush ? "" : "Current branch does not match baseline branch")
}

private func cachedBaselineSettings(error: String? = "GitHub could not be reached") -> AppSettings {
    AppSettings(workspace_path: "/offline-test/workspace", repo_path: "/offline-test/repo", has_openai_key: true,
                openai_model: "gpt-6-luna", openai_model_source: "preset", workspace_status: "ready",
                workspace_seed_version: nil, bundle_seed_version: nil, baseline_status: "cached_fallback",
                baseline_source_url: "https://github.com/aaajiao/aaajiao_scraper.git", baseline_branch: "main",
                baseline_commit: "published-169-commit", baseline_updated_at: "2026-09-07T11:52:06Z", baseline_error: error)
}

@MainActor
private final class ModelTestHelper: ImporterHelper {
    var responseSettings = AppSettings.empty
    var bootstrapStatus = "baseline_synced"
    var holdSync = false
    var syncProcessedCount: Int?
    var syncContinuation: CheckedContinuation<StartSyncResponse, Error>?
    var syncProgressHandler: (@Sendable (HelperProgress) -> Void)?
    var detail: BatchDetailResponse
    var detailsByID: [Int: BatchDetailResponse] = [:]
    var listedBatches: [BatchSummary] = []
    var previews: [ApplyPreview] = []
    var submitCalls = 0
    var syncCalls = 0
    var listCalls = 0
    var previewCalls = 0
    var applyCalls = 0
    var cancelCalls = 0
    var retryIDs: [Int] = []
    var acceptedIDs: [Int] = []
    var updatedFields: [[String: String]] = []
    var updateError: Error?
    var listError: Error?
    var syncError: Error?
    var validationKeys: [String] = []
    var validationResponse = OpenAIKeyValidationResponse(status: "valid", message: "Account access checked")
    var holdValidation = false
    var validationContinuation: CheckedContinuation<OpenAIKeyValidationResponse, Error>?
    var applyWarning: String?
    var remainingAfterApply: Int?
    var holdSubmit = false
    var holdApply = false
    var holdList = false
    var submitContinuation: CheckedContinuation<SubmitURLResponse, Error>?
    var applyContinuation: CheckedContinuation<ApplyResponse, Error>?
    var listContinuation: CheckedContinuation<PendingRecordsResponse, Error>?

    init(detail: BatchDetailResponse) { self.detail = detail }

    func validateOpenAIKey(openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> OpenAIKeyValidationResponse {
        validationKeys.append(openAIKey)
        if holdValidation {
            return try await withCheckedThrowingContinuation { validationContinuation = $0 }
        }
        return validationResponse
    }

    func completeValidation() {
        validationContinuation?.resume(returning: validationResponse)
        validationContinuation = nil
    }

    func bootstrapWorkspace(openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> BootstrapResponse {
        BootstrapResponse(settings: responseSettings, status: bootstrapStatus)
    }
    func listPendingRecords(openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> PendingRecordsResponse {
        listCalls += 1
        if let listError { throw listError }
        if holdList {
            return try await withCheckedThrowingContinuation { listContinuation = $0 }
        }
        return PendingRecordsResponse(settings: responseSettings, batches: listedBatches, pending_records: [])
    }
    func resetWorkspace(openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> BootstrapResponse {
        throw AppTestFailure(message: "Unexpected workspace reset")
    }
    func refreshWorkspaceBaseline(openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> BootstrapResponse {
        throw AppTestFailure(message: "Unexpected baseline refresh")
    }
    func startIncrementalSync(openAIKey: String, openAIModel: String, openAIModelSource: String, onProgress: (@Sendable (HelperProgress) -> Void)?) async throws -> StartSyncResponse {
        syncCalls += 1
        syncProgressHandler = onProgress
        if let syncError { throw syncError }
        if holdSync {
            return try await withCheckedThrowingContinuation { syncContinuation = $0 }
        }
        return StartSyncResponse(batch_id: detail.batch.id, urls_processed: syncProcessedCount ?? detail.total_records)
    }
    func completeSync() {
        syncContinuation?.resume(returning: StartSyncResponse(batch_id: detail.batch.id, urls_processed: syncProcessedCount ?? detail.total_records))
        syncContinuation = nil
        syncProgressHandler = nil
    }
    func submitManualURL(_ url: String, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> SubmitURLResponse {
        submitCalls += 1
        if holdSubmit {
            return try await withCheckedThrowingContinuation { submitContinuation = $0 }
        }
        return SubmitURLResponse(batch_id: detail.batch.id, url: url)
    }
    func completeSubmit() {
        submitContinuation?.resume(returning: SubmitURLResponse(batch_id: detail.batch.id, url: "https://eventstructure.com/work"))
        submitContinuation = nil
    }
    func completeCancellation() {
        submitContinuation?.resume(throwing: HelperClientError.cancelled)
        submitContinuation = nil
    }
    func cancelCurrentCommand() -> Bool {
        cancelCalls += 1
        return submitContinuation != nil
    }
    func completeApply() {
        applyContinuation?.resume(returning: ApplyResponse(batch_id: detail.batch.id, applied_commit_sha: "verified-sha", preview: modelPreview(willPush: true), warning_message: applyWarning, remaining_records: remainingAfterApply))
        applyContinuation = nil
    }
    func completeList() {
        listContinuation?.resume(returning: PendingRecordsResponse(settings: .empty, batches: [], pending_records: []))
        listContinuation = nil
    }
    func acceptRecord(id: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> RecordStatusResponse {
        acceptedIDs.append(id)
        return RecordStatusResponse(id: id, status: "accepted")
    }
    func rejectRecord(id: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> RecordStatusResponse {
        throw AppTestFailure(message: "Unexpected reject")
    }
    func retryRecord(id: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> RecordStatusResponse {
        retryIDs.append(id)
        return RecordStatusResponse(id: id, status: detail.records.first(where: { $0.id == id })?.status ?? "failed")
    }
    func updateRecord(id: Int, fields: [String: String], openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> RecordStatusResponse {
        updatedFields.append(fields)
        if let updateError { throw updateError }
        return RecordStatusResponse(id: id, status: "needs_review")
    }
    func getBatchDetail(batchID: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> BatchDetailResponse { detailsByID[batchID] ?? detail }
    func getApplyPreview(batchID: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> ApplyPreview {
        previewCalls += 1
        return previews.isEmpty ? modelPreview(willPush: true) : previews.removeFirst()
    }
    func applyAcceptedRecords(batchID: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> ApplyResponse {
        applyCalls += 1
        if holdApply {
            return try await withCheckedThrowingContinuation { applyContinuation = $0 }
        }
        return ApplyResponse(batch_id: batchID, applied_commit_sha: "verified-sha", preview: modelPreview(willPush: true), warning_message: applyWarning, remaining_records: remainingAfterApply)
    }
    func deleteBatch(batchID: Int, openAIKey: String, openAIModel: String, openAIModelSource: String) async throws -> DeleteBatchResponse {
        throw AppTestFailure(message: "Unexpected batch deletion")
    }
}

@MainActor
private final class ModelTestPreferences {
    var key = "offline-test-key"
    var selection = OpenAIModelSelection(preset: .gpt6Luna, customModel: "")

    var dependencies: AppModelPreferences {
        AppModelPreferences(
            loadKey: { self.key.isEmpty ? .notFound : .found(self.key) },
            saveKey: { self.key = $0 },
            deleteKey: { self.key = "" },
            loadModel: { self.selection },
            saveModel: { self.selection = $0 }
        )
    }
}
