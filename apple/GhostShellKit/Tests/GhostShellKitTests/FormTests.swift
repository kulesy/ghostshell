import XCTest
@testable import GhostShellKit

final class FormTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private let choice = FormQuestion(type: .choice, question: "Which first?", options: [FormOption(label: "Staging"), FormOption(label: "Production")])
    private let text = FormQuestion(type: .text, question: "Who is told?")
    private let date = FormQuestion(type: .date, question: "When?", earliest: "2026-01-01", latest: "2026-12-31")
    private let slider = FormQuestion(type: .slider, question: "How many?", min: 1, max: 10, step: 1, start: 3, unit: "pods")

    // MARK: Decoding

    func testARecordReadsEachKindOfQuestion() throws {
        let record = try decode(FormRecord.self, """
        {"toolUseId":"fm1","sessionId":"s","title":"Plan","status":"open","questions":[
          {"type":"choice","question":"A","options":[{"label":"One","description":"First"},{"label":"Two"}]},
          {"type":"text","question":"B","placeholder":"Name","optional":true},
          {"type":"date","question":"C","min":"2026-01-01","max":"2026-12-31"},
          {"type":"slider","question":"D","min":1,"max":10,"step":1,"start":3,"unit":"pods"}]}
        """)
        XCTAssertEqual(record.toolUseId, "fm1")
        XCTAssertEqual(record.status, .open)
        XCTAssertFalse(record.settled)
        let q = record.questions
        XCTAssertEqual(q[0].options.map(\.label), ["One", "Two"])
        XCTAssertEqual(q[0].options[0].description, "First")
        XCTAssertEqual(q[1].placeholder, "Name")
        XCTAssertTrue(q[1].optional)
        XCTAssertEqual([q[2].earliest, q[2].latest], ["2026-01-01", "2026-12-31"])
        XCTAssertEqual([q[3].min, q[3].max, q[3].step, q[3].start], [1, 10, 1, 3])
        XCTAssertEqual(q[3].unit, "pods")
    }

    func testAnsweredAndSkippedRecordsAreSettled() throws {
        for word in ["answered", "skipped"] {
            let record = try decode(FormRecord.self, #"{"toolUseId":"a","title":"T","status":"\#(word)","questions":[]}"#)
            XCTAssertTrue(record.settled, word)
        }
    }

    func testAnUnknownKindOfQuestionLeavesTheRecordUnreadable() {
        XCTAssertThrowsError(try decode(FormRecord.self, #"{"toolUseId":"a","title":"T","questions":[{"type":"rating","question":"Q"}]}"#))
    }

    func testASendReplyCarriesTheSettledForm() throws {
        let reply = try decode(SendReply.self, #"{"state":"idle","running":true,"form":{"toolUseId":"fm1","title":"T","status":"answered","questions":[]}}"#)
        XCTAssertEqual(reply.form?.status, .answered)
        XCTAssertNil(try decode(SendReply.self, #"{"state":"idle","running":true}"#).form)
    }

    func testASubagentDetailReadsItsStepsAndReply() throws {
        let detail = try decode(SubagentDetail.self, #"{"id":"a","steps":[{"kind":"tool","label":"Read a.swift","at":1700000000000},{"kind":"text","label":"Looks fine"}],"reply":"Done."}"#)
        XCTAssertEqual(detail.steps.map(\.kind), [.tool, .text])
        XCTAssertEqual(detail.steps[0].at, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNil(detail.steps[1].at)
        XCTAssertEqual(detail.reply, "Done.")
        XCTAssertEqual(try decode(SubagentDetail.self, #"{"steps":[]}"#).reply, "")
    }

    // MARK: Rules

    func testASliderRestsOnWholeStepsInsideItsRange() {
        let half = FormQuestion(type: .slider, question: "q", min: 0, max: 10, step: 0.5, start: 2)
        XCTAssertEqual(FormRules.snap(half, 3.26), 3.5)
        XCTAssertEqual(FormRules.snap(half, 99), 10)
        XCTAssertEqual(FormRules.snap(half, -4), 0)
        XCTAssertEqual(FormRules.initialAnswers([choice, slider]).map(\.value), [0, 3])
    }

    func testDatesNeedARealDayInsideTheRange() {
        XCTAssertTrue(FormRules.dayInRange(date, "2026-12-15"))
        XCTAssertFalse(FormRules.dayInRange(date, "2025-12-31"))
        XCTAssertFalse(FormRules.dayInRange(date, "2027-01-01"))
        XCTAssertFalse(FormRules.dayInRange(date, "2026-02-30"))
        XCTAssertFalse(FormRules.dayInRange(date, "tomorrow"))
        XCTAssertEqual(FormRules.dateHint(date), "2026-01-01 to 2026-12-31")
        XCTAssertEqual(FormRules.dateHint(FormQuestion(type: .date, question: "q", earliest: "2026-01-01")), "2026-01-01 or later")
        XCTAssertEqual(FormRules.dateHint(FormQuestion(type: .date, question: "q")), "")
    }

    func testADayWrittenFromADateReadsBack() throws {
        XCTAssertEqual(FormRules.dayText(try XCTUnwrap(FormRules.date("2026-03-09"))), "2026-03-09")
    }

    func testSendingNeedsEveryRequiredQuestionAnsweredAndNoBadDate() {
        let questions = [choice, text, date, slider]
        var answers = FormRules.initialAnswers(questions)
        XCTAssertFalse(FormRules.canSend(questions, answers))
        answers[0].pick.choose(0, multiSelect: false)
        answers[1].text = "  "
        answers[2].text = "2026-12-15"
        XCTAssertFalse(FormRules.canSend(questions, answers), "A text answer of spaces is no answer")
        answers[1].text = "The platform team"
        XCTAssertTrue(FormRules.canSend(questions, answers))
        answers[2].text = "2027-05-01"
        XCTAssertFalse(FormRules.canSend(questions, answers), "A date outside the range holds the form")
        XCTAssertFalse(FormRules.canSend(questions, Array(answers.dropLast())), "One answer for each question")
    }

    func testAnOptionalQuestionMayBeLeftEmptyButABadDateMayNot() {
        let optionalDate = FormQuestion(type: .date, question: "q", optional: true, earliest: "2026-01-01")
        var answers = [FormAnswer()]
        XCTAssertTrue(FormRules.canSend([optionalDate], answers))
        answers[0].text = "2020-01-01"
        XCTAssertFalse(FormRules.canSend([optionalDate], answers))
    }

    func testTheAnswersMessageNamesTheFormAndEachQuestion() {
        let questions = [choice, text, date, slider]
        var answers = FormRules.initialAnswers(questions)
        answers[0].pick.choose(0, multiSelect: false)
        answers[1].text = " The platform team "
        answers[2].text = "2026-12-15"
        XCTAssertEqual(FormRules.answersMessage(title: "Plan", questions: questions, answers: answers),
                       "Answers to the form \"Plan\":\n\n1. Which first?\nStaging\n\n2. Who is told?\nThe platform team\n\n3. When?\n2026-12-15\n\n4. How many?\n3 pods")
    }

    func testAnEmptyOptionalQuestionSaysNoAnswerAndAChoiceJoinsItsOwnAnswer() {
        let many = FormQuestion(type: .choices, question: "Which?", options: [FormOption(label: "A"), FormOption(label: "B")])
        let optionalText = FormQuestion(type: .text, question: "Note?", optional: true)
        var answers = FormRules.initialAnswers([many, optionalText])
        answers[0].pick.choose(1, multiSelect: true)
        answers[0].pick.type("C", multiSelect: true)
        XCTAssertEqual(FormRules.answersMessage(title: "T", questions: [many, optionalText], answers: answers), "Answers to the form \"T\":\n\n1. Which?\nB, C\n\n2. Note?\nNo answer")
        XCTAssertEqual(FormRules.skipMessage(title: "T"), "Skipped the form \"T\".")
    }

    // MARK: Sending and folding

    func testAFormStandsAloneUnlessItFailed() {
        func call(_ status: ToolStatus) -> ChatItem {
            ChatItem(body: .tool(ToolCall(id: "f", name: "mcp__capcom__show_form", summary: "", input: .object([:]), status: status, output: nil, images: [])))
        }
        XCTAssertFalse(ChatFold.groupable(call(.ok)))
        XCTAssertFalse(ChatFold.groupable(call(.pending)))
        XCTAssertTrue(ChatFold.groupable(call(.failed)))
        XCTAssertTrue(ChatFold.groupable(call(.denied)))
    }

    func testOnlyToolRowsSitCloseTogether() {
        func call(_ name: String, input: JSONObject = [:]) -> ToolCall {
            ToolCall(id: "t", name: name, summary: "", input: .object(input), status: .ok, output: nil, images: [])
        }
        XCTAssertTrue(ChatFold.drawsAsToolRow(call("AskUserQuestion")))
        XCTAssertTrue(ChatFold.drawsAsToolRow(call("Bash")))
        XCTAssertFalse(ChatFold.drawsAsToolRow(call("mcp__capcom__show_form")))
        XCTAssertFalse(ChatFold.drawsAsToolRow(call("mcp__capcom__show_widget", input: ["widget_code": .string("<p>Hi</p>")])))
    }
}
