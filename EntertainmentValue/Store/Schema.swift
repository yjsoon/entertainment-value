import Foundation
import SwiftData

// How the stored library changes over time.
//
// Each released shape of the models is a version. The models the app uses
// are always the latest version. Before changing a stored property, copy the
// current models into a new frozen `SchemaVn` below, exactly as they are,
// then change the live models, add the new version to `LibrarySchema.latest`
// and the plan, and add a stage. Additive changes with defaults can be
// lightweight; anything else needs a custom stage.

/// The models as they shipped before the library was versioned (round
/// three and the monthly recap). Frozen: never edit these.
nonisolated enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Item.self, Log.self, Service.self, Purchase.self] }

    @Model
    final class Item {
        var id: UUID = UUID()
        var kindRaw: String = "film"
        var title: String = ""
        var creator: String?
        var year: Int?
        var artworkURLString: String?
        var providerRaw: String?
        var externalID: String?
        var runtimeMinutes: Int?
        var pageCount: Int?
        var seasonCount: Int?
        var statusRaw: String = "planned"
        var addedAt: Date = Date.now
        var updatedAt: Date = Date.now
        var lastActivityAt: Date = Date.now
        var serviceID: UUID?
        var freeReasonRaw: String?
        var progressModeRaw: String?
        @Relationship(deleteRule: .cascade, inverse: \Log.item)
        var logs: [Log]? = []
        init() {}
    }

    @Model
    final class Log {
        var id: UUID = UUID()
        var date: Date = Date.now
        var kindRaw: String = "session"
        var minutes: Double = 0
        var durationSourceRaw: String = "estimated"
        var page: Int?
        var percent: Double?
        var count: Int = 1
        var season: Int?
        var episode: Int?
        var rating: Double?
        var note: String?
        var serviceID: UUID?
        var freeReasonRaw: String?
        var backdated: Bool = false
        var item: Item?
        init() {}
    }

    @Model
    final class Service {
        var id: UUID = UUID()
        var name: String = ""
        var kindRaw: String = "subscription"
        var primaryKindRaw: String?
        var cycleRaw: String = "monthly"
        var share: Double = 1
        var renewalDay: Int = 1
        var startedAt: Date = Date.now
        var cancelledAt: Date?
        var trialEndsAt: Date?
        var pricesData: Data = Data()
        var createdAt: Date = Date.now
        init() {}
    }

    @Model
    final class Purchase {
        var id: UUID = UUID()
        var itemID: UUID = UUID()
        var serviceID: UUID?
        var amount: Decimal = 0
        var currencyCode: String = "SGD"
        var homeRate: Decimal = 1
        var date: Date = Date.now
        init() {}
    }
}

/// The live models. Version 2 records who wrote each log and whether a
/// service or free reason was chosen or guessed.
nonisolated enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [EntertainmentValue.Item.self, EntertainmentValue.Log.self, EntertainmentValue.Service.self, EntertainmentValue.Purchase.self]
    }
}

nonisolated enum LibrarySchema {
    static let latest = Schema(versionedSchema: SchemaV2.self)
}

nonisolated enum LibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] { [v1ToV2] }

    /// Every new property has a default. Existing logs read as yours and
    /// their service links as guessed, which most of them were. Free reasons
    /// and purchases could only come from you, so those are marked as named,
    /// and an item with a purchase and nothing else is marked bought.
    static let v1ToV2 = MigrationStage.custom(
        fromVersion: SchemaV1.self,
        toVersion: SchemaV2.self,
        willMigrate: nil,
        didMigrate: { context in
            let purchased = Set(try context.fetch(FetchDescriptor<EntertainmentValue.Purchase>()).map(\.itemID))
            for item in try context.fetch(FetchDescriptor<EntertainmentValue.Item>()) {
                if item.freeReasonRaw != nil {
                    item.serviceChosen = true
                } else if item.serviceID == nil, purchased.contains(item.id) {
                    item.bought = true
                    item.serviceChosen = true
                }
                for log in item.logs ?? [] {
                    if log.freeReasonRaw != nil {
                        log.serviceChosen = true
                    } else if log.serviceID == nil, item.bought {
                        log.bought = true
                        log.serviceChosen = true
                    }
                }
            }
            try context.save()
        }
    )
}
