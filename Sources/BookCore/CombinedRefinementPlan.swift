import Foundation

/// A reusable configuration, not an input snapshot. The exact template revision
/// must still exist when selected; the queue freezes its contents at enqueue.
public struct CombinedRefinementPlan: Codable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let refinement: RefinementRecipe
    public let templateID: UUID?
    public let templateRevision: Int?
    public let templateName: String?
    public let preserveCover: Bool

    public init(name: String, refinement: RefinementRecipe, template: TemplateRevision?, preserveCover: Bool) throws {
        guard template == nil || template?.kind == .complete else { throw BookError.invalid("complete template required") }
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.refinement = refinement
        templateID = template?.id
        templateRevision = template?.revision
        templateName = template?.name
        self.preserveCover = preserveCover
        try validate()
    }

    func validate() throws {
        guard !name.isEmpty, name.utf8.count <= 256, name.count <= 64,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.contains(where: { $0.isNewline }) else { throw BookError.invalid("combined plan name") }
        let referenceCount = [templateID != nil, templateRevision != nil, templateName != nil].filter { $0 }.count
        guard referenceCount == 0 || referenceCount == 3,
              templateRevision.map({ $0 > 0 }) ?? true,
              templateName.map({ !$0.isEmpty && $0.utf8.count <= 256 }) ?? true else {
            throw BookError.invalid("combined plan template")
        }
        try refinement.validate()
    }

    public func resolve(in templates: [TemplateRevision]) throws -> TemplateRevision? {
        try validate()
        guard let templateID else { return nil }
        guard let template = templates.first(where: { $0.id == templateID && $0.revision == templateRevision && $0.kind == .complete }) else {
            throw BookError.conflict
        }
        return template
    }

    public func options() throws -> AutomationOptions {
        try validate()
        var result = AutomationOptions()
        result.output = .epub
        result.refinement = refinement
        result.preserveBookCover = preserveCover
        // Never persist blanket confirmation, font authorization, lossy output,
        // or book-specific cover matching data in a reusable plan.
        return result
    }
}

public enum CombinedRefinementCatalog {
    private static let limit = 256 * 1024
    private static func validate(_ plans: [CombinedRefinementPlan]) throws {
        guard plans.count <= 30, Set(plans.map(\.id)).count == plans.count,
              Set(plans.map { $0.name.lowercased() }).count == plans.count else { throw BookError.invalid("combined plan catalog") }
        for plan in plans { try plan.validate() }
    }
    public static func decode(_ bytes: Data) throws -> [CombinedRefinementPlan] {
        if bytes.isEmpty { return [] }
        guard bytes.count <= limit else { throw BookError.limit("combined plan catalog") }
        let plans = try JSONDecoder().decode([CombinedRefinementPlan].self, from: bytes)
        try validate(plans)
        return plans
    }
    public static func encode(_ plans: [CombinedRefinementPlan]) throws -> Data {
        try validate(plans)
        let bytes = try JSONEncoder().encode(plans)
        guard bytes.count <= limit else { throw BookError.limit("combined plan catalog") }
        return bytes
    }
}
