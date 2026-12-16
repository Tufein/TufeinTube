import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SearchResultsParserTests
//
// Exercises Search 2.0 parsing with inline InnerTube JSON (no network):
// videos + channelRenderer/gridChannelRenderer/compactChannelRenderer + playlist
// renderers/lockupViewModel playlists + continuation + didYouMean/showingResultsFor.

private func jsonObject(_ json: String) throws -> [String: Any] {
    let data = Data(json.utf8)
    let object = try JSONSerialization.jsonObject(with: data)
    return try #require(object as? [String: Any])
}

private let mixedSearchPageJSON = """

    {
      "contents": {
        "twoColumnSearchResultsRenderer": {
          "primaryContents": {
            "sectionListRenderer": {
              "contents": [
                {
                  "itemSectionRenderer": {
                    "contents": [
                      {
                        "channelRenderer": {
                          "channelId": "UCchan000001",
                          "title": {"simpleText": "Swift Channel"},
                          "thumbnail": {"thumbnails": [{"url": "https://example.com/ch.jpg"}]},
                          "subscriberCountText": {"simpleText": "@swiftchannel"},
                          "videoCountText": {"simpleText": "1.2M subscribers"},
                          "descriptionSnippet": {"runs": [{"text": "Swift videos"}]}
                        }
                      },
                      {
                        "videoRenderer": {
                          "videoId": "vid00000001",
                          "title": {"runs": [{"text": "Swift Video"}]},
                          "ownerText": {
                            "runs": [{
                              "text": "Swift Channel",
                              "navigationEndpoint": {"browseEndpoint": {"browseId": "UCchan000001"}}
                            }]
                          },
                          "thumbnail": {"thumbnails": [{"url": "https://example.com/v.jpg"}]},
                          "lengthText": {"simpleText": "10:00"},
                          "viewCountText": {"simpleText": "1,234 views"},
                          "publishedTimeText": {"simpleText": "2 days ago"}
                        }
                      },
                      {
                        "playlistRenderer": {
                          "playlistId": "PLlegacy0001",
                          "title": {"simpleText": "Swift Playlist"},
                          "thumbnails": [{"thumbnails": [{"url": "https://example.com/p.jpg"}]}],
                          "videoCountText": {"runs": [{"text": "12 videos"}]}
                        }
                      },
                      {
                        "lockupViewModel": {
                          "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
                          "contentId": "VLPLlockup0002",
                          "metadata": {
                            "lockupMetadataViewModel": {
                              "title": {"content": "Lockup Playlist"}
                            }
                          },
                          "contentImage": {
                            "thumbnailViewModel": {
                              "image": {"sources": [{"url": "https://example.com/l.jpg"}]},
                              "overlays": []
                            }
                          }
                        }
                      }
                    ]
                  }
                },
                {
                  "continuationItemRenderer": {
                    "continuationEndpoint": {
                      "continuationCommand": {"token": "NEXT_PAGE_TOKEN"}
                    }
                  }
                }
              ]
            }
          }
        }
      },
      "didYouMeanRenderer": {
        "correctedQuery": {"runs": [{"text": "swift concurrency"}]}
      }
    }
    """

@Suite("Search 2.0 parser")
struct SearchResultsParserTests {

    @Test("Parses videos, channels, playlists, continuation token and didYouMean together")
    func parsesMixedSearchPage() async throws {
        let json = try jsonObject(mixedSearchPageJSON)

        let api = InnerTubeAPI()
        let page = try await api.parseSearchResultsForTesting(json, title: "Search: sw")

        #expect(page.videos.map(\.id) == ["vid00000001"])
        #expect(page.videos.first?.title == "Swift Video")
        #expect(page.videos.first?.channelId == "UCchan000001")
        #expect(page.channels.map(\.id) == ["UCchan000001"])
        #expect(page.channels.first?.title == "Swift Channel")
        #expect(page.channels.first?.handle == "@swiftchannel")
        #expect(page.channels.first?.subscriberCount == "1.2M subscribers")
        #expect(page.playlists.map(\.id) == ["PLlegacy0001", "PLlockup0002"])
        #expect(page.playlists.first?.title == "Swift Playlist")
        #expect(page.playlists.first?.videoCount == 12)
        #expect(page.playlists.last?.title == "Lockup Playlist")
        #expect(page.nextPageToken == "NEXT_PAGE_TOKEN")
        #expect(page.didYouMean == "swift concurrency")
    }

    @Test("Extracts gridChannelRenderer and compactChannelRenderer with deduplication")
    func parsesGridAndCompactChannelRenderers() async throws {
        let json = try jsonObject(
            """
            {
              "contents": {
                "twoColumnSearchResultsRenderer": {
                  "primaryContents": {
                    "sectionListRenderer": {
                      "contents": [{
                        "itemSectionRenderer": {
                          "contents": [
                            {
                              "gridChannelRenderer": {
                                "channelId": "UCgrid000001",
                                "title": {"runs": [{"text": "Grid Channel"}]},
                                "thumbnail": {"thumbnails": [{"url": "https://example.com/g.jpg"}]}
                              }
                            },
                            {
                              "compactChannelRenderer": {
                                "channelId": "UCcompact01",
                                "title": {"simpleText": "Compact Channel"}
                              }
                            },
                            {
                              "channelRenderer": {
                                "channelId": "UCgrid000001",
                                "title": {"simpleText": "Grid Channel Duplicate"}
                              }
                            },
                            {
                              "channelRenderer": {
                                "navigationEndpoint": {"browseEndpoint": {"browseId": "UCnav0000001"}},
                                "title": {"simpleText": "Navigation Channel"}
                              }
                            }
                          ]
                        }
                      }]
                    }
                  }
                }
              }
            }
            """)

        let api = InnerTubeAPI()
        let page = try await api.parseSearchResultsForTesting(json, title: nil)

        #expect(page.channels.map(\.id) == ["UCgrid000001", "UCcompact01", "UCnav0000001"])
        #expect(page.channels.first?.title == "Grid Channel")
        #expect(page.channels[1].title == "Compact Channel")
        #expect(page.channels[2].title == "Navigation Channel")
    }

    @Test("Parses showingResultsForRenderer correctedQuery")
    func parsesShowingResultsForRenderer() async throws {
        let json = try jsonObject(
            """
            {
              "contents": {
                "twoColumnSearchResultsRenderer": {
                  "primaryContents": {
                    "sectionListRenderer": {
                      "contents": [{
                        "showingResultsForRenderer": {
                          "correctedQuery": {"simpleText": "swift ui"},
                          "originalQuery": {"simpleText": "swift ui2"}
                        }
                      }]
                    }
                  }
                }
              }
            }
            """)

        let api = InnerTubeAPI()
        let didYouMean = await api.parseDidYouMeanForTesting(json)
        #expect(didYouMean == "swift ui")
    }

    @Test("Parses didYouMeanText with label prefix as fallback")
    func parsesDidYouMeanTextFallback() async throws {
        let json = try jsonObject(
            """
            {
              "didYouMeanRenderer": {
                "didYouMeanText": {
                  "runs": [{"text": "Did you mean: "}, {"text": "swift actors"}]
                }
              }
            }
            """)

        let api = InnerTubeAPI()
        let didYouMean = await api.parseDidYouMeanForTesting(json)
        #expect(didYouMean == "swift actors")
    }

    @Test("Absent didYouMean and empty response produce an empty page")
    func emptyPageHasNoCorrectionOrToken() async throws {
        let api = InnerTubeAPI()
        let page = try await api.parseSearchResultsForTesting([:], title: nil)

        #expect(page.videos.isEmpty)
        #expect(page.channels.isEmpty)
        #expect(page.playlists.isEmpty)
        #expect(page.nextPageToken == nil)
        #expect(page.didYouMean == nil)
        #expect(await api.parseDidYouMeanForTesting([:]) == nil)
        #expect(await api.parseSearchContinuationTokenForTesting([:]) == nil)
    }

    @Test("Continuation token parser handles nextContinuationData and continuationCommand wrappers")
    func parsesContinuationTokenVariants() async throws {
        let api = InnerTubeAPI()
        let legacy = try jsonObject(
            """
            {"contents": {"gridRenderer": {"continuations": [{"nextContinuationData": {"continuation": "LEGACY"}}]}}}
            """)
        #expect(await api.parseSearchContinuationTokenForTesting(legacy) == "LEGACY")

        let command = try jsonObject(
            """
            {
              "onResponseReceivedCommands": [{
                "appendContinuationItemsAction": {
                  "continuationItems": [{
                    "continuationItemRenderer": {
                      "continuationEndpoint": {
                        "continuationCommand": {"token": "COMMAND_TOKEN"}
                      }
                    }
                  }]
                }
              }]
            }
            """)
        #expect(await api.parseSearchContinuationTokenForTesting(command) == "COMMAND_TOKEN")
    }
}
