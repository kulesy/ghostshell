import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Ported from test/model-rules.test.mjs. Change them together.
final class ModelMenuRulesTests: XCTestCase {
    private typealias Row = ModelMenuRules.Row
    private let listed = [
        ListedModel(id: "claude-haiku-4-5-20251001", label: "Haiku 4.5"),
        ListedModel(id: "claude-sonnet-5", label: "Sonnet 5"),
        ListedModel(id: "claude-opus-5", label: "Opus 5", fast: true),
        ListedModel(id: "claude-fable-5", label: "Fable 5"),
        ListedModel(id: "claude-opus-4-8", label: "Opus 4.8", fast: true),
        ListedModel(id: "claude-sonnet-5-5", label: "Sonnet 5.5"),
    ]

    private func menu(model: String? = "claude-opus-5-5", effort: String? = "high", fast: Bool = false, listed: [ListedModel]?? = .none, error: String? = nil) -> [ModelMenuRules.Item] {
        ModelMenuRules.menu(model: model, effort: effort, fast: fast, listed: listed ?? self.listed, error: error)
    }

    private func main(_ items: [ModelMenuRules.Item]) -> [Row] {
        guard case .group("Model", _, let rows) = items[0] else { XCTFail("no Model group"); return [] }
        return rows
    }

    private func submenu(_ items: [ModelMenuRules.Item], _ name: String) -> (value: String?, warn: Bool, rows: [Row])? {
        for case .submenu(name, let value, let warn, let rows) in items { return (value, warn, rows) }
        return nil
    }

    private func fastRows(_ items: [ModelMenuRules.Item]) -> [Row]? {
        for case .group("Fast mode", _, let rows) in items { return rows }
        return nil
    }

    private func labels(_ rows: [Row]) -> [String] { rows.map(\.label) }
    private func checked(_ rows: [Row]) -> [String] { rows.filter(\.checked).map(\.label) }
    private func more(_ items: [ModelMenuRules.Item]) -> [Row] { submenu(items, "More models")?.rows ?? [] }
    private func efforts(_ items: [ModelMenuRules.Item]) -> [Row] { submenu(items, "Effort")?.rows ?? [] }

    func testTheFourMainModelsComeFirstWithNoHeadingKeyedOneToFour() {
        let items = menu()
        guard case .group(let name, let heading, let rows) = items[0] else { return XCTFail() }
        XCTAssertEqual(name, "Model")
        XCTAssertFalse(heading)
        XCTAssertEqual(labels(rows), ["Opus 5.5", "Fable 5.2", "Sonnet 5.5", "Haiku 5.5"])
        XCTAssertEqual(rows.map(\.hint), ["1", "2", "3", "4"])
        XCTAssertEqual(items[1], .separator)
    }

    func testTheMenuRunsModelEffortMoreModelsThenFastModeWithASeparatorBetween() {
        let order = menu().map { item -> String in
            switch item {
            case .group(let name, _, _): name
            case .submenu(let label, _, _, _): label
            case .separator: "separator"
            }
        }
        XCTAssertEqual(order, ["Model", "separator", "Effort", "separator", "More models", "separator", "Fast mode"])
    }

    func testTheModelInUseIsTheOneCheckedAndAMainModelPicksItsOwnIDUnlessChecked() {
        XCTAssertEqual(checked(main(menu())), ["Opus 5.5"])
        XCTAssertEqual(checked(main(menu(model: "claude-sonnet-5-5"))), ["Sonnet 5.5"])
        XCTAssertEqual(main(menu()).map(\.pick), [nil, .model("claude-fable-5-2"), .model("claude-sonnet-5-5"), .model("claude-haiku-5-5")])
    }

    func testNoMainModelIsCheckedWhenAnotherIsInUse() {
        XCTAssertEqual(checked(main(menu(model: "claude-opus-4-8"))), [])
        XCTAssertEqual(checked(main(menu(model: nil))), [])
    }

    func testTheEffortRowNamesTheEffortAndOpensLowToMaxWithXhighNamedExtra() throws {
        let effort = try XCTUnwrap(submenu(menu(), "Effort"))
        XCTAssertEqual(effort.value, "High")
        XCTAssertFalse(effort.warn)
        XCTAssertEqual(labels(effort.rows), ["Low", "Medium", "High", "Extra", "Max"])
        XCTAssertEqual(checked(effort.rows), ["High"])
        XCTAssertEqual(effort.rows.map(\.pick), [.effort("low"), .effort("medium"), nil, .effort("xhigh"), .effort("max")])
        XCTAssertEqual(submenu(menu(effort: "xhigh"), "Effort")?.value, "Extra")
    }

    func testMaxIsTheOneEffortWithTheWarningAndTheTipAndItShowsOnTheEffortRowWhileInUse() throws {
        XCTAssertEqual(efforts(menu()).map(\.warn), [false, false, false, false, true])
        XCTAssertEqual(efforts(menu()).map(\.tip), [nil, nil, nil, nil, ModelMenuRules.maxTip])
        XCTAssertEqual(ModelMenuRules.maxTip, "May use excessive tokens resulting in long response times and may hit token limits. Use sparingly for the hardest tasks.")
        let max = try XCTUnwrap(submenu(menu(effort: "max"), "Effort"))
        XCTAssertEqual(max.value, "Max")
        XCTAssertTrue(max.warn)
        XCTAssertEqual(checked(max.rows), ["Max"])
    }

    func testAnEffortTheListDoesNotHoldGetsACheckedRowAtTheEndAndNoEffortChecksNothing() throws {
        let odd = efforts(menu(effort: "ludicrous"))
        XCTAssertEqual(labels(odd), ["Low", "Medium", "High", "Extra", "Max", "ludicrous"])
        XCTAssertEqual(checked(odd), ["ludicrous"])
        XCTAssertNil(odd[5].pick)
        XCTAssertEqual(submenu(menu(effort: "ludicrous"), "Effort")?.value, "ludicrous")
        let none = try XCTUnwrap(submenu(menu(effort: nil), "Effort"))
        XCTAssertNil(none.value)
        XCTAssertEqual(labels(none.rows), ["Low", "Medium", "High", "Extra", "Max"])
        XCTAssertEqual(checked(none.rows), [])
    }

    func testMoreModelsIsTheLongModelThenTheCLIsOthersWithoutTheMainFour() {
        XCTAssertEqual(labels(more(menu())), ["Opus 5.5 (1M)", "Haiku 4.5", "Sonnet 5", "Opus 5", "Fable 5", "Opus 4.8"])
        XCTAssertEqual(more(menu()).compactMap(\.pick), ["claude-opus-5-5[1m]", "claude-haiku-4-5-20251001", "claude-sonnet-5", "claude-opus-5", "claude-fable-5", "claude-opus-4-8"].map { .model($0) })
        XCTAssertEqual(checked(more(menu())), [])
    }

    func testAModelInMoreModelsIsCheckedThereAndSoIsTheLongOne() {
        XCTAssertEqual(checked(more(menu(model: "claude-opus-4-8"))), ["Opus 4.8"])
        XCTAssertEqual(checked(more(menu(model: "claude-opus-5-5[1m]"))), ["Opus 5.5 (1M)"])
        XCTAssertEqual(checked(main(menu(model: "claude-opus-5-5[1m]"))), [])
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-8"))), labels(more(menu())))
    }

    func testAModelTheListsDoNotHoldGetsACheckedRowAtTheEndNamedByModelLabel() {
        let odd = more(menu(model: "claude-opus-4-1"))
        XCTAssertEqual(labels(odd), ["Opus 5.5 (1M)", "Haiku 4.5", "Sonnet 5", "Opus 5", "Fable 5", "Opus 4.8", "Opus 4.1"])
        XCTAssertEqual(checked(odd), ["Opus 4.1"])
        XCTAssertNil(odd.last?.pick)
        XCTAssertEqual(checked(main(menu(model: "claude-opus-4-1"))), [])
    }

    func testAnAliasIsNotResolvedSoItGetsARowOfItsOwn() {
        let alias = more(menu(model: "opus[1m]"))
        XCTAssertEqual(checked(alias), ["Opus (1M)"])
        XCTAssertEqual(alias.count, 7)
        XCTAssertEqual(checked(main(menu(model: "opus[1m]"))), [])
        XCTAssertEqual(checked(more(menu(model: "default"))), ["default"])
    }

    func testTheRowForAnUnlistedModelComesBeforeTheLoadingOrErrorRow() {
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-1", listed: .some(nil)))), ["Opus 5.5 (1M)", "Opus 4.1", "Loading models"])
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-1", listed: .some(nil), error: "No models came back."))), ["Opus 5.5 (1M)", "Opus 4.1", "No models came back."])
    }

    func testARowsIDIsItsKindAndValueAndStaysTheSameWhenTheListArrives() {
        XCTAssertEqual(main(menu()).map(\.id), ["model:claude-opus-5-5", "model:claude-fable-5-2", "model:claude-sonnet-5-5", "model:claude-haiku-5-5"])
        XCTAssertEqual(efforts(menu()).map(\.id), ["effort:low", "effort:medium", "effort:high", "effort:xhigh", "effort:max"])
        for model in ["opus[1m]", "claude-opus-4-8"] {
            let before = more(menu(model: model, listed: .some(nil))).first(where: \.checked)
            let after = more(menu(model: model)).first(where: \.checked)
            XCTAssertEqual(before?.id, "model:\(model)")
            XCTAssertEqual(after?.id, before?.id, model)
        }
        XCTAssertEqual(more(menu(model: "claude-opus-4-1")).last?.id, "model:claude-opus-4-1")
        XCTAssertEqual(efforts(menu(effort: "ludicrous")).last?.id, "effort:ludicrous")
    }

    func testWhileTheModelsLoadMoreModelsShowsTheLongModelAndADisabledLoadingRow() {
        let loading = more(menu(listed: .some(nil)))
        XCTAssertEqual(labels(loading), ["Opus 5.5 (1M)", "Loading models"])
        XCTAssertTrue(loading[1].disabled)
        XCTAssertNil(loading[1].pick)
        XCTAssertFalse(labels(more(menu())).contains("Loading models"))
    }

    func testWhenTheModelsCannotBeLoadedTheErrorShowsInADisabledRowAndTheLongModelStillWorks() {
        let failed = more(menu(listed: .some(nil), error: "Claude did not answer in time."))
        XCTAssertEqual(labels(failed), ["Opus 5.5 (1M)", "Claude did not answer in time."])
        XCTAssertTrue(failed[1].disabled)
        XCTAssertEqual(failed[0].pick, .model("claude-opus-5-5[1m]"))
    }

    func testAnEmptyListLeavesOnlyTheLongModel() {
        XCTAssertEqual(labels(more(menu(listed: .some([])))), ["Opus 5.5 (1M)"])
    }

    func testTheFastSwitchShowsForAModelThatTakesItAndAPressAsksForTheOther() throws {
        let off = try XCTUnwrap(fastRows(menu()))
        XCTAssertEqual(off.count, 1)
        XCTAssertEqual(off[0].label, "Enable fast mode")
        XCTAssertEqual(off[0].isOn, false)
        XCTAssertEqual(off[0].pick, .fast(true))
        guard case .group(_, let heading, _) = menu().last else { return XCTFail() }
        XCTAssertTrue(heading, "its heading shows")
        let on = try XCTUnwrap(fastRows(menu(fast: true)))
        XCTAssertEqual(on[0].isOn, true)
        XCTAssertEqual(on[0].pick, .fast(false))
        XCTAssertFalse(on[0].checked, "a switch is a checkbox item, not a radio item")
    }

    func testFastModeIsLeftOutForAModelThatCannotTakeItAndNoSeparatorHangs() {
        XCTAssertNil(fastRows(menu(model: "claude-fable-5-2")))
        XCTAssertNil(fastRows(menu(model: "claude-haiku-4-5-20251001")))
        XCTAssertNil(fastRows(menu(model: nil)))
        guard case .submenu("More models", _, _, _) = menu(model: "claude-fable-5-2").last else { return XCTFail("a separator hangs at the end") }
    }

    func testFastModeShowsForAListedModelWhoseFlagIsSetAndBeforeTheListOnlyForOpus() {
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-4-8")))
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-5")))
        XCTAssertNotNil(fastRows(menu(listed: .some(nil))))
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-5-5[1m]", listed: .some(nil))))
        XCTAssertNil(fastRows(menu(model: "claude-opus-4-8", listed: .some(nil))))
        XCTAssertNil(fastRows(menu(model: "claude-sonnet-5-5", listed: .some(nil))))
    }

    func testOnceTheListHoldsAModelItsFlagDecidesEvenForOpus() {
        XCTAssertNil(fastRows(menu(listed: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5", fast: false)])))
        XCTAssertNotNil(fastRows(menu(listed: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5", fast: true)])))
    }

    func testTheButtonShowsTheModelFastWhenOnAndTakenTheEffortAndWhetherItIsMax() {
        func button(_ model: String?, _ effort: String?, _ fast: Bool, _ listed: [ListedModel]?) -> ModelMenuRules.Button {
            ModelMenuRules.button(model: model, effort: effort, fast: fast, listed: listed)
        }
        XCTAssertEqual(button("claude-opus-5-5", "high", true, nil), .init(model: "Opus 5.5", fast: true, effort: "High", max: false))
        XCTAssertEqual(button("claude-opus-5-5", "max", false, listed), .init(model: "Opus 5.5", fast: false, effort: "Max", max: true))
        XCTAssertEqual(button("claude-sonnet-5-5", "xhigh", false, listed), .init(model: "Sonnet 5.5", fast: false, effort: "Extra", max: false))
        XCTAssertFalse(button("claude-fable-5-2", "high", true, listed).fast)
        XCTAssertFalse(button("claude-opus-4-8", "high", true, nil).fast)
        XCTAssertTrue(button("claude-opus-4-8", "high", true, listed).fast)
        XCTAssertTrue(button("claude-opus-5-5[1m]", "high", true, nil).fast)
        XCTAssertFalse(button(nil, "high", true, nil).fast)
        XCTAssertEqual(button("opus[1m]", "ludicrous", false, listed), .init(model: "Opus (1M)", fast: false, effort: "ludicrous", max: false))
        XCTAssertEqual(button("claude-opus-4-1", nil, false, listed), .init(model: "Opus 4.1", fast: false, effort: nil, max: false))
        XCTAssertEqual(button(nil, nil, false, nil), .init(model: nil, fast: false, effort: nil, max: false))
        XCTAssertEqual(button("", nil, false, nil), .init(model: nil, fast: false, effort: nil, max: false))
    }

    func testTheButtonsNameBeginsWithTheWordsItShows() {
        func label(_ model: String?, _ fast: Bool, _ effort: String?) -> String { ModelMenuRules.Button(model: model, fast: fast, effort: effort, max: false).label }
        XCTAssertEqual(label("Opus 5.5", true, "Max"), "Opus 5.5 Fast, Max effort")
        XCTAssertEqual(label("Opus 5.5", false, "High"), "Opus 5.5, High effort")
        XCTAssertEqual(label("Sonnet 5.5", false, nil), "Sonnet 5.5")
        XCTAssertEqual(label(nil, false, nil), "Model")
        XCTAssertEqual(ModelMenuRules.button(model: "claude-opus-5-5", effort: "max", fast: true, listed: nil).label, "Opus 5.5 Fast, Max effort")
    }

    private var keys: [String: String] { ModelMenuRules.keys(ModelMenuRules.menu(model: nil, effort: nil, fast: false, listed: nil, error: nil)) }

    func testTheFourModelsHaveTheKeysOneToFour() {
        XCTAssertEqual(keys, ["Opus 5.5": "1", "Fable 5.2": "2", "Sonnet 5.5": "3", "Haiku 5.5": "4"])
    }

    #if os(macOS)
    @MainActor func testTheNumberKeysAreOnTheRowsOnlyWhileTheMenuIsOpen() {
        let menu = NSMenu()
        for title in ["Opus 5.5", "Fable 5.2", "Sonnet 5.5", "Haiku 5.5", "More models"] { menu.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        ModelMenuKeys.opened(menu, keys: keys)
        XCTAssertEqual(menu.items.map(\.keyEquivalent), ["1", "2", "3", "4", ""])
        XCTAssertEqual(menu.items[1].keyEquivalentModifierMask, [])
        ModelMenuKeys.closed(menu, keys: keys)
        XCTAssertEqual(menu.items.map(\.keyEquivalent), ["", "", "", "", ""])
    }

    @MainActor func testAnotherMenuKeepsItsOwnKeys() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Opus 5.5", action: nil, keyEquivalent: "o")
        ModelMenuKeys.opened(menu, keys: keys)
        ModelMenuKeys.closed(menu, keys: keys)
        XCTAssertEqual(menu.items[0].keyEquivalent, "o")
    }
    #endif
}
