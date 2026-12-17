import Foundation

runAppTests(
    openAIModelSettingsTests()
        + appUtilitiesTests()
        + importerDTOTests()
        + reviewTextTests()
        + helperClientErrorTests()
        + helperProcessTests()
)

await runAsyncAppTests(appModelTests())
