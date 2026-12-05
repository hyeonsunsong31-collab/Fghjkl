import XCTest
@testable import JarvisCore

final class MediaSourcesTests: XCTestCase {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    func testLicencesAreReadInEveryForm() {
        XCTAssertEqual(MediaLicense.parse("CC BY-SA 4.0").code, "by-sa")
        XCTAssertEqual(MediaLicense.parse("CC BY-SA 4.0").version, "4.0")
        XCTAssertEqual(MediaLicense.parse("", url: "http://creativecommons.org/licenses/by/3.0/").code, "by")
        XCTAssertEqual(MediaLicense.parse("", url: "http://creativecommons.org/licenses/by/3.0/").version, "3.0")
        XCTAssertEqual(MediaLicense.parse("Public domain").code, "pdm")
        XCTAssertEqual(MediaLicense.parse("pdm").code, "pdm")
        XCTAssertEqual(MediaLicense.parse("CC0").code, "cc0")
        XCTAssertEqual(MediaLicense.parse("", url: "https://creativecommons.org/publicdomain/zero/1.0/").code, "cc0")
        XCTAssertEqual(MediaLicense.parse("cc-by-nc-sa", version: "2.0").code, "by-nc-sa")
        XCTAssertEqual(MediaLicense.parse("by-nd").code, "by-nd")
        XCTAssertEqual(MediaLicense.parse("by", version: "2.0").code, "by")
        XCTAssertEqual(MediaLicense.parse("All rights reserved").code, "unknown")

        XCTAssertTrue(MediaLicense.parse("CC BY 4.0").reusable)
        XCTAssertTrue(MediaLicense.parse("CC0").reusable)
        XCTAssertTrue(MediaLicense.nasa.reusable)
        XCTAssertFalse(MediaLicense.parse("CC BY-NC 2.0").reusable)
        XCTAssertTrue(MediaLicense.parse("CC BY-NC 2.0").nonCommercialOnly)
        XCTAssertTrue(MediaLicense.parse("CC BY-ND 4.0").noDerivatives)
        XCTAssertFalse(MediaLicense.parse("CC0").needsCredit)
        XCTAssertTrue(MediaLicense.parse("CC BY 4.0").needsCredit)
        XCTAssertEqual(MediaLicense.parse("CC BY-SA 3.0").shortName, "CC BY-SA 3.0")
        XCTAssertEqual(MediaLicense.parse("CC BY 4.0").url, "https://creativecommons.org/licenses/by/4.0/")
    }

    func testSearchAddressesNeedNoKey() {
        let q = MediaQuery(text: "coral reef & fish", kind: .image, count: 5)
        for provider in MediaProvider.allCases {
            guard let url = MediaSources.searchURL(provider, q) else { return XCTFail("no URL for \(provider)") }
            XCTAssertEqual(url.scheme, "https")
            let s: String = url.absoluteString
            XCTAssertFalse(s.contains(" "), s)
            XCTAssertFalse(s.lowercased().contains("api_key"), s)
            XCTAssertFalse(s.contains("& fish"), "the query must be escaped: \(s)")
        }
        XCTAssertTrue(MediaSources.searchURL(.nasa, q)!.absoluteString.hasPrefix("https://images-api.nasa.gov/search?q=coral%20reef%20%26%20fish"))
        XCTAssertTrue(MediaSources.searchURL(.openverse, q)!.absoluteString.contains("license=cc0,pdm,by,by-sa"))
        var nc = q
        nc.allowNonCommercial = true
        XCTAssertTrue(MediaSources.searchURL(.openverse, nc)!.absoluteString.contains("by-nc"))
        XCTAssertTrue(MediaSources.searchURL(.wikimedia, q)!.absoluteString.contains("origin=*"))
        let video = MediaQuery(text: "ocean", kind: .video, count: 3)
        XCTAssertTrue(MediaSources.searchURL(.nasa, video)!.absoluteString.contains("media_type=video"))
        XCTAssertTrue(MediaSources.searchURL(.archive, video)!.absoluteString.contains("mediatype"))
    }

    func testNASAResults() {
        let json = """
        {"collection":{"items":[
          {"data":[{"nasa_id":"PIA12235","title":"Saturn's Rings","media_type":"image","center":"JPL"}],
           "links":[{"href":"https://images-assets.nasa.gov/image/PIA12235/PIA12235~thumb.jpg","rel":"preview"}]},
          {"data":[{"nasa_id":"launch_01","title":"Launch","media_type":"video","center":"KSC","photographer":"Bill Ingalls"}],
           "links":[{"href":"https://images-assets.nasa.gov/video/launch_01/launch_01~thumb.jpg","rel":"preview"}]}
        ]}}
        """
        let images: [MediaItem] = MediaSources.parse(.nasa, data(json), query: MediaQuery(text: "saturn", kind: .image))
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images[0].id, "PIA12235")
        XCTAssertEqual(images[0].mediaURL, "https://images-assets.nasa.gov/image/PIA12235/PIA12235~large.jpg")
        XCTAssertEqual(images[0].creator, "NASA/JPL")
        XCTAssertEqual(images[0].license.code, "nasa")
        XCTAssertTrue(images[0].credit.contains("Saturn's Rings"))
        XCTAssertTrue(images[0].credit.contains("NASA Image and Video Library"))

        let clips: [MediaItem] = MediaSources.parse(.nasa, data(json), query: MediaQuery(text: "launch", kind: .video))
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].creator, "Bill Ingalls")
        XCTAssertTrue(clips[0].mediaURL.hasSuffix("~orig.mp4"))
    }

    func testOpenverseKeepsOnlyReusableLicences() {
        let json = """
        {"result_count":3,"results":[
          {"id":"a1","title":"Red fox","creator":"Jane","license":"by","license_version":"2.0",
           "license_url":"https://creativecommons.org/licenses/by/2.0/","url":"https://live.staticflickr.com/1/fox.jpg",
           "foreign_landing_url":"https://www.flickr.com/photos/jane/1","thumbnail":"https://api.openverse.org/v1/images/a1/thumb/","width":1024,"height":768},
          {"id":"a2","title":"Fox again","creator":"Joe","license":"by-nd","license_version":"2.0","url":"https://example.org/2.jpg",
           "foreign_landing_url":"https://example.org/2"},
          {"id":"a3","title":"Night fox","creator":"Ann","license":"by-nc","license_version":"2.0","url":"https://example.org/3.jpg",
           "foreign_landing_url":"https://example.org/3"}
        ]}
        """
        let strict: [MediaItem] = MediaSources.parse(.openverse, data(json), query: MediaQuery(text: "fox", kind: .image))
        XCTAssertEqual(strict.map { $0.id }, ["a1"])
        XCTAssertEqual(strict[0].width, 1024)
        XCTAssertEqual(strict[0].credit, "\u{201C}Red fox\u{201D} by Jane (CC BY 2.0), Openverse")

        var personal = MediaQuery(text: "fox", kind: .image)
        personal.allowNonCommercial = true
        let loose: [MediaItem] = MediaSources.parse(.openverse, data(json), query: personal)
        // No-derivatives stays out: panning and cropping change the picture.
        XCTAssertEqual(loose.map { $0.id }, ["a1", "a3"])
    }

    func testWikimediaResultsKeepTheRanking() {
        let json = """
        {"query":{"pages":{
          "200":{"pageid":200,"title":"File:Second.jpg","index":2,"imageinfo":[{"url":"https://upload.wikimedia.org/2.jpg",
            "thumburl":"https://upload.wikimedia.org/thumb/2.jpg","descriptionurl":"https://commons.wikimedia.org/wiki/File:Second.jpg",
            "width":4000,"height":3000,"mime":"image/jpeg","extmetadata":{"LicenseShortName":{"value":"CC BY-SA 4.0"},
            "Artist":{"value":"<a href=\\"//commons.wikimedia.org/wiki/User:Ann\\">Ann &amp; Bo</a>"}}}]},
          "100":{"pageid":100,"title":"File:First castle.jpg","index":1,"imageinfo":[{"url":"https://upload.wikimedia.org/1.jpg",
            "descriptionurl":"https://commons.wikimedia.org/wiki/File:First_castle.jpg","width":800,"height":600,"mime":"image/jpeg",
            "extmetadata":{"LicenseShortName":{"value":"Public domain"},"ObjectName":{"value":"Old castle"}}}]},
          "300":{"pageid":300,"title":"File:Clip.webm","index":3,"imageinfo":[{"url":"https://upload.wikimedia.org/3.webm",
            "descriptionurl":"x","mime":"video/webm","extmetadata":{"LicenseShortName":{"value":"CC BY 4.0"}}}]},
          "400":{"pageid":400,"title":"File:Logo.png","index":4,"imageinfo":[{"url":"https://upload.wikimedia.org/4.png",
            "descriptionurl":"y","mime":"image/png","extmetadata":{"LicenseShortName":{"value":"Fair use"}}}]}
        }}}
        """
        let items: [MediaItem] = MediaSources.parse(.wikimedia, data(json), query: MediaQuery(text: "castle", kind: .image))
        XCTAssertEqual(items.map { $0.id }, ["100", "200"])
        XCTAssertEqual(items[0].title, "Old castle")
        XCTAssertEqual(items[0].license.code, "pdm")
        XCTAssertEqual(items[1].title, "Second")
        XCTAssertEqual(items[1].creator, "Ann & Bo")
        // A large file is fetched as its 1920-wide thumbnail.
        XCTAssertEqual(items[1].mediaURL, "https://upload.wikimedia.org/thumb/2.jpg")

        let clips: [MediaItem] = MediaSources.parse(.wikimedia, data(json), query: MediaQuery(text: "castle", kind: .video))
        XCTAssertEqual(clips.map { $0.id }, ["300"])
    }

    func testInternetArchiveItemsAndFiles() {
        let search = """
        {"response":{"numFound":2,"docs":[
          {"identifier":"ocean_waves_1080","title":"Ocean Waves","creator":"Sea Films","licenseurl":"http://creativecommons.org/licenses/by/3.0/"},
          {"identifier":"private_film","title":"Private","licenseurl":"http://creativecommons.org/licenses/by-nc-nd/3.0/"}
        ]}}
        """
        let items: [MediaItem] = MediaSources.parse(.archive, data(search), query: MediaQuery(text: "ocean", kind: .video))
        XCTAssertEqual(items.map { $0.id }, ["ocean_waves_1080"])
        XCTAssertEqual(items[0].pageURL, "https://archive.org/details/ocean_waves_1080")
        XCTAssertEqual(MediaSources.archiveFilesURL(identifier: "ocean_waves_1080")?.absoluteString, "https://archive.org/metadata/ocean_waves_1080")

        let files = """
        {"files":[
          {"name":"waves.ogv","format":"Ogg Video","size":"9000000"},
          {"name":"waves_huge.mp4","format":"MPEG4","size":"900000000"},
          {"name":"waves 720.mp4","format":"h.264","size":"40000000"},
          {"name":"waves_tiny.mp4","format":"MPEG4","size":"100000"}
        ]}
        """
        XCTAssertEqual(MediaSources.archiveMediaURL(identifier: "ocean_waves_1080", metadata: data(files)),
                       "https://archive.org/download/ocean_waves_1080/waves%20720.mp4")
        XCTAssertNil(MediaSources.archiveMediaURL(identifier: "x", metadata: data("{\"files\":[]}")))
    }

    func testBrokenAnswersGiveNothing() {
        for provider in MediaProvider.allCases {
            XCTAssertTrue(MediaSources.parse(provider, data("not json"), query: MediaQuery(text: "x", kind: .image)).isEmpty)
            XCTAssertTrue(MediaSources.parse(provider, data("{}"), query: MediaQuery(text: "x", kind: .image)).isEmpty)
        }
    }

    func testQueriesFollowThePlan() {
        var brief = VideoBrief.parse("a rocket launching into space")
        brief.seconds = 8
        let plan: VideoPlan = VideoPlanner.plan(brief)
        let queries = MediaSources.queries(for: plan)
        XCTAssertFalse(queries.isEmpty)
        XCTAssertEqual(queries.first?.0, .nasa, "space goes to NASA first")
        XCTAssertTrue(queries.contains { $0.1.text.contains("rocket") })

        var forest = VideoBrief.parse("a fox in a forest at night")
        forest.seconds = 6
        let fq = MediaSources.queries(for: VideoPlanner.plan(forest), kind: .video)
        XCTAssertFalse(fq.contains { $0.0 == .nasa }, "NASA is only asked about space")
        XCTAssertTrue(fq.contains { $0.0 == .archive })
        XCTAssertTrue(fq.contains { $0.1.text.contains("forest") })

        XCTAssertEqual(MediaSources.searchWords(setting: "beach", timeOfDay: "sunset", subjects: ["dog"]), "dog sandy beach sunset")
        XCTAssertEqual(MediaSources.searchWords(setting: "space", timeOfDay: "night", subjects: ["slime"]), "nebula galaxy")
    }

    func testPlainTextFromHTMLCredits() {
        XCTAssertEqual(MediaSources.plain("<span class=\"x\">Photo by <b>Kim</b></span>\n  &quot;2020&quot;"), "Photo by Kim \"2020\"")
        XCTAssertEqual(MediaSources.plain("plain"), "plain")
    }
}
