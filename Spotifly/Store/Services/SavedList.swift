//
//  SavedList.swift
//  Spotifly
//
//  A library list the collection service lists whole: the saved albums, the followed artists.
//

import Foundation

/// The order of a library list the collection service names whole, and its pages.
///
/// The order is read with the first page, and the pages after it are cut from it. A page fills
/// in from metadata only what the store does not hold yet, so a refresh or a new sort costs the
/// one collection read and nothing for entities already shown.
@MainActor
final class SavedList {
    /// How many entries one library page shows.
    static let pageLimit = 50

    private var order: [String] = []

    /// Entries removed since the order was read, which a later page must not bring back.
    private var removed: Set<String> = []

    /// Records a removal from the library, for the pages still to come.
    func remove(_ id: String) {
        removed.insert(id)
    }

    /// Records a save, undoing an earlier `remove`. The store shows the entry first already, and
    /// a later page that names it again is not appended twice (`AppStore.appendUserAlbumIds`).
    func add(_ id: String) {
        removed.remove(id)
    }

    /// One page from `offset`: the ids it shows, how many entries it covered, and how many the
    /// list holds. `readOrder` runs for the first page. `fetch` reads the entities the store
    /// lacks and `store` writes them, after the cancellation check that a superseded run needs
    /// (see `AlbumService.loadUserAlbums`). An entry Spotify no longer has drops out rather than
    /// leaving a blank row.
    func page<Entity>(
        at offset: Int,
        readOrder: () async throws -> [String],
        isStored: (String) -> Bool,
        fetch: ([String]) async throws -> [String: Entity],
        store: ([Entity]) -> Void,
    ) async throws -> (ids: [String], received: Int, total: Int) {
        if offset == 0 {
            let order = try await readOrder()
            try Task.checkCancellation()
            self.order = order
            removed = []
        }

        let ids = Array(order.dropFirst(offset).prefix(Self.pageLimit))
        let missing = ids.filter { !isStored($0) }
        if !missing.isEmpty {
            let fetched = try await fetch(missing)
            try Task.checkCancellation()
            store(Array(fetched.values))
        }
        return (ids.filter { isStored($0) && !removed.contains($0) }, ids.count, order.count)
    }
}
