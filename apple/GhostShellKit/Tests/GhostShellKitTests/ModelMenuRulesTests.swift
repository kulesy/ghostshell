import XCTest
@testable import GhostShellKit
@testable import GhostShellScreens

/// Ported from test/model-rules.test.mjs. Change them together.
final class ModelMenuRulesTests: XCTestCase {
    private typealias Row = ModelMenuRules.Row
    /// The CLI's list as the server sends it, the main models by alias and then older ones. Opus 6.0 is made up, so nothing here can know it.
    private let listed = [
        ListedModel(id: "claude-opus-6-0", label: "Opus 6.0", fast: true, alias: "opus"),
        ListedModel(id: "claude-fable-5-2", label: "Fable 5.2", alias: "fable"),
        ListedModel(id: "claude-sonnet-5-6", label: "Sonnet 5.6", alias: "sonnet"),
        ListedModel(id: "claude-haiku-5-5", label: "Haiku 5.5", alias: "haiku"),
        ListedModel(id: "claude-haiku-4-5-20251001", label: "Haiku 4.5"),
        ListedModel(id: "claude-opus-5-5", label: "Opus 5.5", fast: true),
        ListedModel(id: "claude-opus-4-8", label: "Opus 4.8", fast: true),
    ]

    private func menu(model: String? = "claude-opus-6-0", effort: String? = "high", fast: Bool = false, listed: [ListedModel]?? = .none, error: String? = nil) -> [ModelMenuRules.Item] {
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
        XCTAssertEqual(labels(rows), ["Opus 6.0", "Fable 5.2", "Sonnet 5.6", "Haiku 5.5"])
        XCTAssertEqual(rows.map(\.hint), ["1", "2", "3", "4"])
        XCTAssertEqual(items[1], .separator)
    }

    func testTheKeysStopAtNineHoweverManyMainModelsTheListNames() {
        let ten = (0..<10).map { ListedModel(id: "claude-x-\($0)", label: "X \($0)", alias: "x\($0)") }
        XCTAssertEqual(main(menu(listed: ten)).map(\.hint), ["1", "2", "3", "4", "5", "6", "7", "8", "9", nil])
    }

    func testBeforeTheListAndFromAListThatNamesNoAliasTheMainRowsAreTheAliases() {
        let old = listed.map { ListedModel(id: $0.id, label: $0.label, fast: $0.fast) }
        let without: [[ListedModel]?] = [nil, [], old]
        for list in without {
            XCTAssertEqual(labels(main(menu(listed: .some(list)))), ["Opus", "Fable", "Sonnet", "Haiku"])
            XCTAssertEqual(main(menu(model: "x", listed: .some(list))).map(\.pick), [.model("opus"), .model("fable"), .model("sonnet"), .model("haiku")])
            XCTAssertEqual(labels(more(menu(model: "opus", listed: .some(list)))), list.map { $0.map(\.label) } ?? ["Loading models"])
        }
        XCTAssertEqual(checked(main(menu(model: "opus", listed: old))), ["Opus"])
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
        XCTAssertEqual(checked(main(menu())), ["Opus 6.0"])
        XCTAssertEqual(checked(main(menu(model: "claude-sonnet-5-6"))), ["Sonnet 5.6"])
        XCTAssertEqual(main(menu()).map(\.pick), [nil, .model("claude-fable-5-2"), .model("claude-sonnet-5-6"), .model("claude-haiku-5-5")])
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

    func testMoreModelsIsTheCLIsOthersWithoutTheMainOnesAndNoAddedRow() {
        XCTAssertEqual(labels(more(menu())), ["Haiku 4.5", "Opus 5.5", "Opus 4.8"])
        XCTAssertEqual(more(menu()).compactMap(\.pick), ["claude-haiku-4-5-20251001", "claude-opus-5-5", "claude-opus-4-8"].map { .model($0) })
        XCTAssertEqual(checked(more(menu())), [])
    }

    func testAModelInMoreModelsIsCheckedThereAndGetsNoSecondRow() {
        XCTAssertEqual(checked(more(menu(model: "claude-opus-5-5"))), ["Opus 5.5"])
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-8"))), labels(more(menu())))
    }

    func testAChatOnALongModelGetsACheckedRowAtTheEndThatPicksNothing() {
        let cases: [(String, [ListedModel]?, String)] = [("claude-opus-6-0[1m]", listed, "Opus 6.0 (1M)"), ("opus[1m]", listed, "Opus 6.0 (1M)"), ("opus[1m]", nil, "Opus (1M)")]
        for (model, list, label) in cases {
            let rows = more(menu(model: model, listed: .some(list))).filter { !$0.disabled }
            XCTAssertEqual(rows.last?.label, label, model)
            XCTAssertEqual(checked(rows), [label], model)
            XCTAssertNil(rows.last?.pick, model)
            XCTAssertEqual(checked(main(menu(model: model, listed: .some(list)))), [], model)
        }
    }

    func testWithNothingForMoreModelsItAndItsSeparatorAreLeftOut() {
        let mains = listed.filter { $0.alias != nil }
        XCTAssertNil(submenu(menu(listed: mains), "More models"))
        XCTAssertEqual(menu(listed: mains).filter { $0 == .separator }.count, 2)
        guard case .submenu("Effort", _, _, _) = menu(model: "claude-fable-5-2", listed: mains).last else { return XCTFail("a separator hangs at the end") }
        XCTAssertNotNil(submenu(menu(model: "claude-opus-4-1", listed: mains), "More models"))
        XCTAssertNotNil(submenu(menu(listed: mains, error: "No models came back."), "More models"))
    }

    func testAModelTheListsDoNotHoldGetsACheckedRowAtTheEndNamedByModelLabel() {
        let odd = more(menu(model: "claude-opus-4-1"))
        XCTAssertEqual(labels(odd), ["Haiku 4.5", "Opus 5.5", "Opus 4.8", "Opus 4.1"])
        XCTAssertEqual(checked(odd), ["Opus 4.1"])
        XCTAssertNil(odd.last?.pick)
        XCTAssertEqual(checked(main(menu(model: "claude-opus-4-1"))), [])
    }

    func testAnAliasTicksTheRowOfTheModelItStandsForAndAddsNoRow() {
        XCTAssertEqual(checked(main(menu(model: "opus"))), ["Opus 6.0"])
        XCTAssertEqual(labels(more(menu(model: "opus"))), labels(more(menu())))
        XCTAssertEqual(checked(more(menu(model: "opus"))), [])
        XCTAssertEqual(checked(more(menu(model: "default"))), ["default"], "default is not an alias in this list")
    }

    func testTheRowForAnUnlistedModelComesBeforeTheLoadingOrErrorRow() {
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-1", listed: .some(nil)))), ["Opus 4.1", "Loading models"])
        XCTAssertEqual(labels(more(menu(model: "claude-opus-4-1", listed: .some(nil), error: "No models came back."))), ["Opus 4.1", "No models came back."])
    }

    func testTheMainRowsAndALongChatsOwnRowKeepTheirIDsWhenTheListArrives() {
        XCTAssertEqual(main(menu(listed: .some(nil))).map(\.id), ["model:opus", "model:fable", "model:sonnet", "model:haiku"])
        XCTAssertEqual(main(menu()).map(\.id), main(menu(listed: .some(nil))).map(\.id))
        XCTAssertEqual(more(menu(model: "opus[1m]")).last?.id, "model:opus[1m]")
        XCTAssertEqual(more(menu(model: "opus[1m]", listed: .some(nil))).first?.id, "model:opus[1m]")
        XCTAssertEqual(efforts(menu()).map(\.id), ["effort:low", "effort:medium", "effort:high", "effort:xhigh", "effort:max"])
        let before = more(menu(model: "claude-opus-4-8", listed: .some(nil))).first(where: \.checked)
        let after = more(menu(model: "claude-opus-4-8")).first(where: \.checked)
        XCTAssertEqual(before?.id, "model:claude-opus-4-8")
        XCTAssertEqual(after?.id, before?.id, "the same row, though it moved")
        XCTAssertEqual(more(menu(model: "claude-opus-4-1")).last?.id, "model:claude-opus-4-1")
        XCTAssertEqual(efforts(menu(effort: "ludicrous")).last?.id, "effort:ludicrous")
    }

    func testWhileTheModelsLoadMoreModelsShowsADisabledLoadingRow() {
        let loading = more(menu(model: "opus", listed: .some(nil)))
        XCTAssertEqual(labels(loading), ["Loading models"])
        XCTAssertTrue(loading[0].disabled)
        XCTAssertNil(loading[0].pick)
        XCTAssertFalse(labels(more(menu())).contains("Loading models"))
    }

    func testWhenTheModelsCannotBeLoadedTheErrorShowsInADisabledRow() {
        let failed = more(menu(model: "opus", listed: .some(nil), error: "Claude did not answer in time."))
        XCTAssertEqual(labels(failed), ["Claude did not answer in time."])
        XCTAssertTrue(failed[0].disabled)
    }

    func testAnEmptyListLeavesNoMoreModels() {
        XCTAssertNil(submenu(menu(model: "opus", listed: .some([])), "More models"))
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
        XCTAssertNil(fastRows(menu(model: "fable")))
        XCTAssertNil(fastRows(menu(model: "claude-haiku-4-5-20251001")))
        XCTAssertNil(fastRows(menu(model: nil)))
        guard case .submenu("More models", _, _, _) = menu(model: "claude-fable-5-2").last else { return XCTFail("a separator hangs at the end") }
    }

    func testFastModeShowsForAListedModelWhoseFlagIsSetAndBeforeTheListOnlyForOpus55() {
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-4-8")))
        XCTAssertNotNil(fastRows(menu(model: "opus")), "an alias takes the flag of its model")
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-5-5", listed: .some(nil))))
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-5-5[1m]", listed: .some(nil))))
        XCTAssertNil(fastRows(menu(model: "claude-opus-4-8", listed: .some(nil))))
        XCTAssertNil(fastRows(menu(model: "claude-sonnet-5-5", listed: .some(nil))))
        XCTAssertNil(fastRows(menu(model: "opus", listed: .some(nil))), "which Opus it is is not known yet")
    }

    func testOnceTheListHoldsAModelItsFlagDecidesEvenForOpus55() {
        XCTAssertNil(fastRows(menu(model: "claude-opus-5-5", listed: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5", fast: false)])))
        XCTAssertNotNil(fastRows(menu(model: "claude-opus-5-5", listed: [ListedModel(id: "claude-opus-5-5", label: "Opus 5.5", fast: true)])))
    }

    func testTheButtonShowsTheModelFastWhenOnAndTakenTheEffortAndWhetherItIsMax() {
        func button(_ model: String?, _ effort: String?, _ fast: Bool, _ listed: [ListedModel]?) -> ModelMenuRules.Button {
            ModelMenuRules.button(model: model, effort: effort, fast: fast, listed: listed)
        }
        XCTAssertEqual(button("claude-opus-5-5", "high", true, nil), .init(model: "Opus 5.5", fast: true, effort: "High", max: false))
        XCTAssertEqual(button("claude-opus-5-5", "max", false, listed), .init(model: "Opus 5.5", fast: false, effort: "Max", max: true))
        XCTAssertEqual(button("sonnet", "xhigh", false, listed), .init(model: "Sonnet 5.6", fast: false, effort: "Extra", max: false))
        XCTAssertFalse(button("claude-fable-5-2", "high", true, listed).fast)
        XCTAssertFalse(button("claude-opus-4-8", "high", true, nil).fast)
        XCTAssertTrue(button("claude-opus-4-8", "high", true, listed).fast)
        XCTAssertTrue(button("claude-opus-5-5[1m]", "high", true, nil).fast)
        XCTAssertFalse(button(nil, "high", true, nil).fast)
        XCTAssertEqual(button("opus[1m]", "ludicrous", false, listed), .init(model: "Opus 6.0 (1M)", fast: false, effort: "ludicrous", max: false))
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

    func testTheModelMenuIsToldByItsEffortSubmenuWhateverItsModels() {
        XCTAssertTrue(ModelMenuRules.isModelMenu(["Opus 6.0", "Fable 5.2", "", "Effort: High", "", "More models"]))
        XCTAssertTrue(ModelMenuRules.isModelMenu(["Opus", "", "Effort", "", "More models"]))
        XCTAssertTrue(ModelMenuRules.isModelMenu(["Opus", "", "Effort"]))
        XCTAssertFalse(ModelMenuRules.isModelMenu(["Opus 5.5", "Rename"]))
        XCTAssertFalse(ModelMenuRules.isModelMenu([]))
    }
}
