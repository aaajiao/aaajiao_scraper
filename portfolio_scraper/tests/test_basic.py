"""
Tests for basic scraper functionality.

Tests BasicScraperMixin methods:
- Sitemap parsing
- Incremental mode with lastmod comparison
- URL validation rules
- Fallback main page scanning
"""

from unittest.mock import MagicMock, patch

import pytest
from bs4 import BeautifulSoup

from scraper import AaajiaoScraper
from scraper.basic import (
    page_text_for_checks,
    text_lines_keeping_inline,
    title_cn_is_supported,
    value_is_supported,
)


class TestGetAllWorkLinks:
    """Test suite for get_all_work_links method."""

    def test_full_mode_parses_sitemap(self, scraper_with_mock_cache, mock_sitemap_xml):
        """Test full mode returns all valid work links."""
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = mock_sitemap_xml.encode()
            mock_get.return_value = mock_response
            
            links = scraper_with_mock_cache.get_all_work_links(incremental=False)
            
            # Should return 2 work links (excluding /about)
            assert len(links) == 2
            assert "https://eventstructure.com/work/test-1" in links
            assert "https://eventstructure.com/work/test-2" in links
            assert "https://eventstructure.com/about" not in links

    def test_full_mode_saves_to_cache(self, scraper_with_mock_cache, mock_sitemap_xml, temp_cache_dir):
        """Test that full mode saves sitemap to cache."""
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = mock_sitemap_xml.encode()
            mock_get.return_value = mock_response
            
            scraper_with_mock_cache.get_all_work_links(incremental=False)
            
            # Check cache file exists
            cache_file = temp_cache_dir / "sitemap_lastmod.json"
            assert cache_file.exists()

    def test_incremental_mode_detects_new_urls(self, scraper_with_mock_cache, temp_cache_dir):
        """Test incremental mode detects new URLs."""
        # Save old sitemap
        old_sitemap = {
            "https://eventstructure.com/work/test-1": "2024-01-01"
        }
        scraper_with_mock_cache._save_sitemap_cache(old_sitemap)
        
        # New sitemap with additional URL
        new_sitemap_xml = """<?xml version="1.0"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    <url>
        <loc>https://eventstructure.com/work/test-1</loc>
        <lastmod>2024-01-01</lastmod>
    </url>
    <url>
        <loc>https://eventstructure.com/work/test-2</loc>
        <lastmod>2024-01-02</lastmod>
    </url>
</urlset>"""
        
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = new_sitemap_xml.encode()
            mock_get.return_value = mock_response
            
            links = scraper_with_mock_cache.get_all_work_links(incremental=True)
            
            # Should only return new URL
            assert len(links) == 1
            assert "https://eventstructure.com/work/test-2" in links

    def test_incremental_mode_detects_modified_urls(self, scraper_with_mock_cache):
        """Test incremental mode detects modified URLs by lastmod."""
        # Old sitemap
        old_sitemap = {
            "https://eventstructure.com/work/test-1": "2024-01-01"
        }
        scraper_with_mock_cache._save_sitemap_cache(old_sitemap)
        
        # Same URL but newer lastmod
        new_sitemap_xml = """<?xml version="1.0"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    <url>
        <loc>https://eventstructure.com/work/test-1</loc>
        <lastmod>2024-01-15</lastmod>
    </url>
</urlset>"""
        
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = new_sitemap_xml.encode()
            mock_get.return_value = mock_response
            
            links = scraper_with_mock_cache.get_all_work_links(incremental=True)
            
            # Should return modified URL
            assert len(links) == 1
            assert "https://eventstructure.com/work/test-1" in links

    def test_incremental_mode_no_changes(self, scraper_with_mock_cache, caplog):
        """Test incremental mode with no changes."""
        import logging
        caplog.set_level(logging.INFO)

        # Identical sitemap
        sitemap_data = {
            "https://eventstructure.com/work/test-1": "2024-01-01"
        }
        scraper_with_mock_cache._save_sitemap_cache(sitemap_data)

        sitemap_xml = """<?xml version="1.0"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
    <url>
        <loc>https://eventstructure.com/work/test-1</loc>
        <lastmod>2024-01-01</lastmod>
    </url>
</urlset>"""

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = sitemap_xml.encode()
            mock_get.return_value = mock_response

            links = scraper_with_mock_cache.get_all_work_links(incremental=True)

            # Should return empty list
            assert len(links) == 0
            assert "No updates detected" in caplog.text

    def test_sitemap_failure_triggers_fallback(self, scraper_with_mock_cache, caplog):
        """Test that sitemap failure triggers fallback scanning."""
        import logging
        caplog.set_level(logging.INFO)

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            # First call (sitemap) fails
            mock_get.side_effect = [
                Exception("Sitemap timeout"),
                MagicMock(status_code=200, content=b"<html></html>")
            ]

            links = scraper_with_mock_cache.get_all_work_links(incremental=False)

            # Should have attempted fallback
            assert "Sitemap parsing failed" in caplog.text
            assert "Attempting to scan main page" in caplog.text


class TestFallbackScanMainPage:
    """Test suite for _fallback_scan_main_page method."""

    def test_extracts_links_from_main_page(self, scraper_with_mock_cache):
        """Test extraction of links from main page HTML."""
        html = """
        <html>
            <body>
                <a href="https://eventstructure.com/work/art1">Art 1</a>
                <a href="/work/art2">Art 2</a>
                <a href="https://eventstructure.com/about">About</a>
            </body>
        </html>
        """
        
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response
            
            links = scraper_with_mock_cache._fallback_scan_main_page()
            
            # Should extract work links and convert relative URLs
            assert len(links) == 2
            assert "https://eventstructure.com/work/art1" in links
            assert "https://eventstructure.com/work/art2" in links

    def test_fallback_handles_errors_gracefully(self, scraper_with_mock_cache, caplog):
        """Test that fallback handles errors and returns empty list."""
        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_get.side_effect = Exception("Network error")
            
            links = scraper_with_mock_cache._fallback_scan_main_page()
            
            assert links == []
            assert "Main page scanning failed" in caplog.text


class TestIsValidWorkLink:
    """Test suite for _is_valid_work_link method."""

    def test_valid_work_link(self, scraper_with_mock_cache):
        """Test that valid work links are accepted."""
        valid_urls = [
            "https://eventstructure.com/work/my-artwork",
            "https://eventstructure.com/project/2024",
            "https://eventstructure.com/installation-name",
        ]
        
        for url in valid_urls:
            assert scraper_with_mock_cache._is_valid_work_link(url) is True

    def test_invalid_navigation_links(self, scraper_with_mock_cache):
        """Test that navigation links are rejected."""
        invalid_urls = [
            "https://eventstructure.com/",
            "https://eventstructure.com/about",
            "https://eventstructure.com/contact",
            "https://eventstructure.com/cv",
            "https://eventstructure.com/aaajiao",
        ]
        
        for url in invalid_urls:
            assert scraper_with_mock_cache._is_valid_work_link(url) is False

    def test_tag_pages_rejected(self, scraper_with_mock_cache):
        """Test that tag archive pages are rejected."""
        tag_urls = [
            "https://eventstructure.com/tag/video",
            "https://eventstructure.com/tag/installation",
        ]
        
        for url in tag_urls:
            assert scraper_with_mock_cache._is_valid_work_link(url) is False

    def test_external_domain_rejected(self, scraper_with_mock_cache):
        """Test that URLs from other domains are rejected."""
        external_urls = [
            "https://google.com/work/test",
            "https://example.com/art",
        ]
        
        for url in external_urls:
            assert scraper_with_mock_cache._is_valid_work_link(url) is False

    def test_rss_feed_rejected(self, scraper_with_mock_cache):
        """Test that RSS/feed URLs are rejected."""
        feed_urls = [
            "https://eventstructure.com/rss",
            "https://eventstructure.com/feed",
        ]
        
        for url in feed_urls:
            assert scraper_with_mock_cache._is_valid_work_link(url) is False

    def test_sitemap_url_rejected(self, scraper_with_mock_cache):
        """Test that sitemap URL is rejected."""
        assert scraper_with_mock_cache._is_valid_work_link("https://eventstructure.com/sitemap") is False


class TestExtractMetadataBS4:
    """Test suite for extract_metadata_bs4 method - materials and credits extraction."""

    def test_extracts_physical_materials(self, scraper_with_mock_cache):
        """Test extraction of physical materials from HTML."""
        html = """
        <html>
            <div class="project_title">Test Work / 测试作品</div>
            <div class="project_content">
                2024
                Video Installation / 视频装置
                LED, acrylic, wood
                Dimension variable / 尺寸可变
                Some long description that goes on and on to explain the artwork
                in detail and provide context about the artistic vision behind it.
            </div>
        </html>
        """

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response

            result = scraper_with_mock_cache.extract_metadata_bs4(
                "https://eventstructure.com/test-work"
            )

            assert result is not None
            assert result["title"] == "Test Work"
            assert result["title_cn"] == "测试作品"
            assert result["year"] == "2024"
            assert "LED" in result["materials"] or "acrylic" in result["materials"]
            assert result["credits"] == ""

    def test_separates_credits_from_materials(self, scraper_with_mock_cache):
        """Test that credits are extracted separately from materials."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                2024
                Installation
                concept: aaajiao; sound: yang2; software: aaajiao
                Some description about the work.
            </div>
        </html>
        """

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response

            result = scraper_with_mock_cache.extract_metadata_bs4(
                "https://eventstructure.com/test-work"
            )

            assert result is not None
            # Credits should be extracted, materials should be empty
            assert "concept:" in result["credits"] or "aaajiao" in result["credits"]
            assert result["materials"] == ""

    def test_extracts_photo_credits(self, scraper_with_mock_cache):
        """Test extraction of photo credits."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                2024
                Sculpture
                Photo: Trevor Good
                Silicone, fiberglass
            </div>
        </html>
        """

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response

            result = scraper_with_mock_cache.extract_metadata_bs4(
                "https://eventstructure.com/test-work"
            )

            assert result is not None
            assert "Photo" in result["credits"] or "Trevor" in result["credits"]
            # Materials should contain silicone/fiberglass, not photo credit
            if result["materials"]:
                assert "Photo" not in result["materials"]

    def test_handles_bilingual_materials(self, scraper_with_mock_cache):
        """Test extraction of bilingual materials format."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                2024
                Print
                Screen printing, silicone skin / 丝网印刷、硅胶皮
                180 x 180 cm
            </div>
        </html>
        """

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response

            result = scraper_with_mock_cache.extract_metadata_bs4(
                "https://eventstructure.com/test-work"
            )

            assert result is not None
            # Should extract bilingual materials line
            assert "screen printing" in result["materials"].lower() or "丝网印刷" in result["materials"]

    def test_type_not_polluted_by_credits(self, scraper_with_mock_cache):
        """Test that type field is not polluted by credits info."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                2024
                Photo: John Smith
                Video Installation
                LED screens
            </div>
        </html>
        """

        with patch.object(scraper_with_mock_cache.session, "get") as mock_get:
            mock_response = MagicMock()
            mock_response.status_code = 200
            mock_response.content = html.encode()
            mock_get.return_value = mock_response

            result = scraper_with_mock_cache.extract_metadata_bs4(
                "https://eventstructure.com/test-work"
            )

            assert result is not None
            # Type should be Video Installation, not Photo credit
            if result["type"]:
                assert "Video" in result["type"] or "Installation" in result["type"]
                assert "Photo:" not in result["type"]


def _extract_from_html(scraper, html: str):
    """Run extract_metadata_bs4 on an HTML string instead of a live page."""
    with patch.object(scraper.session, "get") as mock_get:
        mock_response = MagicMock()
        mock_response.status_code = 200
        mock_response.content = html.encode()
        mock_get.return_value = mock_response
        return scraper.extract_metadata_bs4("https://eventstructure.com/test-work")


class TestTextLinesKeepingInline:
    """Test suite for text_lines_keeping_inline."""

    @staticmethod
    def _lines(html: str):
        return text_lines_keeping_inline(BeautifulSoup(html, "html.parser").div)

    def test_inline_tags_stay_on_their_line(self):
        """A link and an italic title do not split the sentence around them."""
        html = '<div>adapted from <a href="#">a novel, <i>Liquid Left</i></a>. You play as didi.</div>'
        assert self._lines(html) == ["adapted from a novel, Liquid Left. You play as didi."]

    def test_br_and_block_tags_start_a_new_line(self):
        """Line breaks and block elements still separate lines."""
        html = "<div>First line<br>Second line<p>Third <b>line</b></p><div>Fourth line</div></div>"
        assert self._lines(html) == ["First line", "Second line", "Third line", "Fourth line"]

    def test_source_newlines_start_a_new_line(self):
        """Newlines in the source text separate lines, as get_text(separator) did."""
        html = "<div>2024\nVideo Installation\nLED, <span>acrylic</span>, wood</div>"
        assert self._lines(html) == ["2024", "Video Installation", "LED, acrylic, wood"]

    def test_control_labels_keep_their_own_line(self):
        """Slideshow controls and file-type links are not glued to the text beside them."""
        html = (
            '<div><a href="#">Previous</a> <a href="#">Next image</a> <span>(1 of 5)</span> '
            '<a href="#">Fullscreen</a> A sentence about the work. <a href="#">.vimeo</a></div>'
        )
        assert self._lines(html) == [
            "Previous",
            "Next image",
            "(1 of 5)",
            "Fullscreen",
            "A sentence about the work.",
            ".vimeo",
        ]

    def test_unknown_tags_stay_on_their_line(self):
        """A literal "<org.a>" in the page source is a tag to the parser and to a browser,
        and a browser keeps the text around it on one line."""
        html = "<div>he created his new work <org.a> by visualizing news portals.</div>"
        assert self._lines(html) == ["he created his new work  by visualizing news portals."]

    def test_comments_are_left_out(self):
        """HTML comments are not text."""
        assert self._lines("<div>Before<!-- hidden --> after</div>") == ["Before after"]


class TestDescriptionKeepsInlineText:
    """Descriptions keep the words inside links and other inline tags.

    Regression: "Liquid Left" was stored as "... game adapted from\\n\\n. You play as
    didi ...", with the linked words missing. The markup follows the live pages.
    """

    def test_link_inside_sentence_is_kept(self, scraper_with_mock_cache):
        """The linked words stay in the sentence, which stays one paragraph."""
        html = """
        <html>
            <div class="project_title">Liquid Left / 剩余液体</div>
            <div class="project_content">
                Liquid Left/ 剩余液体<br/>
                Game/ 游戏<br/>
                2025<br/>
                <br/>
                didi v2.0 of Liquid Left is a 2.5D atmospheric narrative exploration game adapted from<a href="https://example.org/novel" target="_blank"> xindi's fiction Liquid Left</a>. You play as didi, a sentient droplet navigating a breathing, organic world.<br/>
                <br/>
                The game is divided into chapters, each introducing unique mechanics that serve as metaphors.<br/>
                <a href="https://vimeo.com/1">.vimeo</a><br/>
                <div class="slideshow_nav"><a href="#">Previous</a>
                <span>/</span>
                <a href="#">Next image</a>
                <span>(1 of 10)</span></div>
                <a href="#" id="fullscreen">Fullscreen</a>
            </div>
        </html>
        """

        result = _extract_from_html(scraper_with_mock_cache, html)

        assert result is not None
        assert result["description_en"] == (
            "didi v2.0 of Liquid Left is a 2.5D atmospheric narrative exploration game "
            "adapted from xindi's fiction Liquid Left. You play as didi, a sentient droplet "
            "navigating a breathing, organic world.\n\n"
            "The game is divided into chapters, each introducing unique mechanics that "
            "serve as metaphors."
        )

    def test_link_at_start_of_sentence_is_kept(self, scraper_with_mock_cache):
        """A sentence that opens with a link keeps its first words, in both languages."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                <a href="http://example.org">Xindanwei</a> is the first and largest multidisciplinary coworking community in the country.<br>
                “<a href="http://example.org">新单位</a>”是中国最早的协作式工作空间和中国最先锋的草根创意社群之一，我们在中国和世界范围聚合并支持创业者和创新者，共同创造崭新的模式和方法。
            </div>
        </html>
        """

        result = _extract_from_html(scraper_with_mock_cache, html)

        assert result is not None
        assert result["description_en"].startswith("Xindanwei is the first and largest")
        assert result["description_cn"].startswith("“新单位”是中国最早的协作式工作空间")

    def test_link_at_end_of_sentence_is_kept(self, scraper_with_mock_cache):
        """A sentence that ends with a link keeps its last words."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                An ambient breathing animation decodes the fields one after another using <a href="https://example.org">Pretext</a>.<br>
                Another paragraph that is long enough to be read as a description of the work.
            </div>
        </html>
        """

        result = _extract_from_html(scraper_with_mock_cache, html)

        assert result is not None
        assert result["description_en"] == (
            "An ambient breathing animation decodes the fields one after another using "
            "Pretext.\n\n"
            "Another paragraph that is long enough to be read as a description of the work."
        )

    def test_link_with_a_short_label_is_not_a_description(self, scraper_with_mock_cache):
        """ "@ https://..." reaches 60 characters only through its link and stays out."""
        html = """
        <html>
            <div class="project_title">Test Work</div>
            <div class="project_content">
                @ <a href="https://example.org/artworks/a-long-path-to-the-work?from=a-long-slug">https://example.org/artworks/a-long-path-to-the-work?from=a-long-slug</a><br>
                A paragraph that is long enough to be read as a description of the work itself.<br>
                From http://example.org/a-long-path-to-a-source-file-that-is-plain-text.html
            </div>
        </html>
        """

        result = _extract_from_html(scraper_with_mock_cache, html)

        assert result is not None
        # The plain-text URL line was a description before the inline change and still is.
        assert result["description_en"] == (
            "A paragraph that is long enough to be read as a description of the work itself.\n\n"
            "From http://example.org/a-long-path-to-a-source-file-that-is-plain-text.html"
        )

    def test_metadata_fields_are_unchanged_by_inline_tags(self, scraper_with_mock_cache):
        """Year, type and materials are still read from the per-tag lines."""
        html = """
        <html>
            <div class="project_title">Test Work / 测试作品</div>
            <div class="project_content">
                2024<br>
                Video Installation / 视频装置<br>
                LED, acrylic, wood<br>
                Some long description that goes on and on, with <i>a title in italics</i>, to explain the artwork.
            </div>
        </html>
        """

        result = _extract_from_html(scraper_with_mock_cache, html)

        assert result is not None
        assert result["year"] == "2024"
        assert "LED" in result["materials"]
        assert result["description_en"] == (
            "Some long description that goes on and on, with a title in italics, "
            "to explain the artwork."
        )


PAGE = """
Org.a
installation / 装置
-PVC sheet with UV print / 油透 UV 打印
30 x 30 x 27cm
video 4'30''
2016
aaajiao (Xu Wenkai) is a media artist and a media and internet activist, he created his new work Org.a by visualizing Chinese mainstream news portals wireframe from 1999 to 2016.
本项目首次呈现于湖南路REFORMERart城市公共艺术空间。
"""


class TestValueIsSupported:
    """value_is_supported: is an extracted value the page's own text?"""

    def test_copied_text_is_supported(self):
        assert value_is_supported("PVC sheet with UV print", PAGE)
        assert value_is_supported("本项目首次呈现于湖南路REFORMERart城市公共艺术空间。", PAGE)

    def test_reformatted_values_are_supported(self):
        """Spacing, case, order and the dimension sign do not matter."""
        assert value_is_supported("UV print, PVC sheet", PAGE)
        assert value_is_supported("30 × 30 × 27 cm", PAGE)
        assert value_is_supported("00:04:30", PAGE)

    def test_schema_examples_are_not_supported(self):
        """The extraction schema's own examples, used as values on pages without them."""
        assert not value_is_supported("LED, acrylic, wood", PAGE)
        assert not value_is_supported("Dimension variable", PAGE)

    def test_numbers_must_be_written_together(self):
        """75, 75 and 140 scattered over a page are not a size of 75 x 75 x 140 cm."""
        page = PAGE + "\n75 visitors, 75 days, 140 works"
        assert not value_is_supported("75 x 75 x 140 cm", page)
        assert not value_is_supported("00:03:30", PAGE)

    def test_summary_and_translation_are_not_supported(self):
        summary = (
            "Org.a is an installation that explores the intersection of news portals "
            "and digital landscapes, inviting viewers to reflect on information."
        )
        assert not value_is_supported(summary, PAGE)
        translation = "This project was first shown at the REFORMERart public art space on Hunan Road."
        assert not value_is_supported(translation, PAGE)
        assert not value_is_supported("这件作品探讨了数字与物理景观之间的关系，利用多种材料创造出触觉体验。", PAGE)

    def test_copy_with_small_edits_is_supported(self):
        edited = (
            "aaajiao (Xu Wenkai) is a media artist and a media and internet activist. "
            "He created his new work Org.a by visualizing Chinese mainstream news portals' "
            "wireframes from 1999 to 2016."
        )
        assert value_is_supported(edited, PAGE)

    def test_half_invented_text_is_not_supported(self):
        half = (
            "aaajiao (Xu Wenkai) is a media artist and a media and internet activist. "
            "The installation invites the audience to reflect on the materiality of "
            "screens and on how the digital age reshapes perception."
        )
        assert not value_is_supported(half, PAGE)

    def test_strict_needs_the_value_as_written(self):
        assert value_is_supported("PVC sheet with UV print", PAGE, strict=True)
        assert not value_is_supported("UV print, PVC sheet", PAGE, strict=True)


class TestTitleCnIsSupported:
    """title_cn_is_supported: does the page give this Chinese title?"""

    def test_title_line(self):
        page = "WYSIWYG\nWYSIWYG / 所见即所得\ninstallation / 装置"
        assert title_cn_is_supported("所见即所得", page, "WYSIWYG")

    def test_type_and_materials_halves_are_not_titles(self):
        assert not title_cn_is_supported("装置", PAGE, "Org.a")
        assert not title_cn_is_supported("油透 UV 打印", PAGE, "Org.a")

    def test_translation_is_not_a_title(self):
        assert not title_cn_is_supported("组织.a", PAGE, "Org.a")

    def test_titles_written_as_titles(self):
        assert title_cn_is_supported("暴食", "Gluttony\n艺术家aaajiao的个人项目“暴食／Gluttony”。", "Gluttony")
        assert title_cn_is_supported("屏幕一代", "《屏幕一代》系列作品的一次小结。", "The Screen Generation")
        assert title_cn_is_supported("柔软", "Soft\nPrevious\n柔软", "Soft")
        assert title_cn_is_supported(
            "记忆贩卖机", "记忆贩卖机（2009），是艺术家基于可预见的科技进步所提出的一项“发明”。",
            "memory vending machines",
        )

    def test_bilingual_title_with_words_between(self):
        page = "放心 integriert / 一般 qualifiziert / 不放心 nicht integriert"
        assert title_cn_is_supported("放心 / 一般 / 不放心", page, "放心 integriert / 一般 qualifiziert / 不放心 nicht integriert")

    def test_empty_is_supported(self):
        assert title_cn_is_supported("", PAGE, "Org.a")


class TestPageTextForChecks:
    """page_text_for_checks keeps the work's title and content, not the rest of the page."""

    def test_reads_title_and_content_only(self):
        html = """
        <html>
            <div class="sidebar">Dimension variable / 尺寸可变 (another work)</div>
            <div class="project_title">Org.a</div>
            <div class="project_content">installation / 装置<br>he created <org.a> by visualizing portals.</div>
            <script>var size = "75 x 75 x 140 cm";</script>
        </html>
        """
        text = page_text_for_checks(BeautifulSoup(html, "html.parser"))
        assert text.split("\n")[0] == "Org.a"
        assert "installation / 装置" in text
        assert "尺寸可变" not in text
        assert "75 x 75" not in text

    def test_extract_metadata_bs4_records_the_page_text(self, scraper_with_mock_cache):
        html = """
        <html>
            <div class="project_title">Test Work / 测试作品</div>
            <div class="project_content">2024<br>Video Installation / 视频装置</div>
        </html>
        """
        _extract_from_html(scraper_with_mock_cache, html)
        text = scraper_with_mock_cache._page_texts["https://eventstructure.com/test-work"]
        assert text.split("\n") == ["Test Work / 测试作品", "2024", "Video Installation / 视频装置"]
