import Testing
import Foundation
@testable import Cartaux_Project_Manager

@MainActor
struct MediaAssetListPerformanceTests {
    private func reference(_ files: [MediaFile], query: String, kind: MediaFileKind?,
                           category: MediaCategory?, sort: MediaSortOrder) -> [MediaFile] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = files.filter { file in
            (text.isEmpty || file.title.localizedCaseInsensitiveContains(text)
                || file.fileName.localizedCaseInsensitiveContains(text)
                || file.category.title.localizedCaseInsensitiveContains(text))
            && (kind == nil || MediaFileKind.from(fileName: file.fileName) == kind)
            && (category == nil || file.category == category)
        }
        return filtered.sorted { a, b in
            switch sort {
            case .newest: return a.dateAdded > b.dateAdded
            case .oldest: return a.dateAdded < b.dateAdded
            case .name: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .kind:
                let ka = MediaFileKind.from(fileName: a.fileName), kb = MediaFileKind.from(fileName: b.fileName)
                return ka != kb ? ka.rawValue < kb.rawValue : a.dateAdded > b.dateAdded
            case .category:
                return a.category != b.category ? a.category.sortIndex < b.category.sortIndex : a.dateAdded > b.dateAdded
            }
        }
    }

    @Test func cachedResultsMatchExistingFiltersSortsUnicodeAndTies() {
        let names = ["Bild 10", "Bild 2", "Müller", "CAFÉ", "Straße", "東京", "Clip"]
        let extensions = ["jpg", "MOV", "png", "wav", "pdf", "", "mp4"]
        let files = names.indices.map { i in
            MediaFile(title: names[i], fileName: "\(names[i]).\(extensions[i])",
                      category: MediaCategory.allCases[i % MediaCategory.allCases.count],
                      dateAdded: Date(timeIntervalSince1970: Double(i % 3)))
        }
        let cache = MediaAssetListCache()
        for sort in MediaSortOrder.allCases {
            for query in ["", "  ", "MÜLLER", ".mov", "CAFÉ", "Bild", "unauffindbar"] {
                for kind in [nil] + MediaFileKind.allCases.map(Optional.some) {
                    for category in [nil] + MediaCategory.allCases.map(Optional.some) {
                        let result = cache.snapshot(files: files, revision: 1, search: query,
                            kind: kind, category: category, sort: sort)
                        #expect(result.files == reference(files, query: query, kind: kind, category: category, sort: sort))
                        #expect(result.kindCounts.values.reduce(0, +) == files.count)
                        #expect(result.categoryCounts.values.reduce(0, +) == files.count)
                    }
                }
            }
        }
        #expect(cache.indexBuildCount == 1)
        #expect(cache.sortBuildCount == MediaSortOrder.allCases.count)
    }

    @Test func selectionRendersReuseSnapshotAndLibraryMutationsRefreshIt() {
        let manager = MediaLibraryManager()
        manager.library.mediaAssets = [MediaFile(title: "Before", fileName: "a.mov")]
        func snapshot() -> MediaAssetListCache.Snapshot {
            manager.mediaAssetList.snapshot(files: manager.library.mediaAssets, revision: manager.libraryRevision,
                search: "", kind: nil, category: nil, sort: .newest)
        }
        let first = snapshot()
        for _ in 0..<100 { #expect(snapshot() === first) }
        #expect(manager.mediaAssetList.indexBuildCount == 1)
        #expect(manager.mediaAssetList.sortBuildCount == 1)
        #expect(manager.mediaAssetList.filterBuildCount == 1)
        manager.library.mediaAssets[0].title = "After"
        #expect(snapshot().files.first?.title == "After")
        manager.library.mediaAssets[0].fileName = "a.png"
        #expect(snapshot().kindCounts[.image] == 1)
        manager.library.mediaAssets.removeAll()
        #expect(snapshot().files.isEmpty)
        #expect(snapshot().kindCounts.isEmpty)
    }

    @Test func largeLibraryRepeatedRenderBenchmark() {
        let files = (0..<5_000).map { i in
            MediaFile(title: "Clip \(5000 - i)", fileName: "\(i).\(i.isMultiple(of: 2) ? "mov" : "png")",
                      dateAdded: Date(timeIntervalSince1970: Double(i)))
        }
        let expected = reference(files, query: "", kind: nil, category: nil, sort: .kind)
        let oldStart = ContinuousClock.now
        for _ in 0..<20 {
            #expect(reference(files, query: "", kind: nil, category: nil, sort: .kind).first?.id == expected.first?.id)
        }
        let old = ContinuousClock.now - oldStart
        let cache = MediaAssetListCache()
        let newStart = ContinuousClock.now
        for _ in 0..<20 {
            #expect(cache.snapshot(files: files, revision: 1, search: "", kind: nil, category: nil, sort: .kind).files.first?.id == expected.first?.id)
        }
        let new = ContinuousClock.now - newStart
        #expect(cache.sortBuildCount == 1)
        print("MEDIA_LIST_BENCHMARK 5,000 files, 20 renders including cold cache: previous=\(old), cached=\(new)")
    }
}
