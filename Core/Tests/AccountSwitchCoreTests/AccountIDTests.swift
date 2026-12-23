import Testing
@testable import AccountSwitchCore

struct AccountIDTests {
    @Test(arguments: ["a", "7", "work", "work-2", "2nd", "work-", "a--b", String(repeating: "a", count: 32)])
    func accepts(_ text: String) { #expect(AccountID(text)?.text == text) }

    @Test(arguments: [
        "", "-work", "Work", "wörk", "work_2", "work 2", "a/b", "a.b", "wor\u{212A}", "work\n",
        String(repeating: "a", count: 33),
    ])
    func refuses(_ text: String) { #expect(AccountID(text) == nil) }

    @Test(arguments: [
        ("Work", "work"), ("My Client", "my-client"), ("  Café & Co.  ", "cafe-co"), ("A__B", "a-b"),
        ("2nd job", "2nd-job"), ("日本", "account"), ("", "account"), ("---", "account"),
        (String(repeating: "x", count: 40), String(repeating: "x", count: 32)),
        (String(repeating: "x", count: 31) + " y", String(repeating: "x", count: 31)),
    ])
    func comesFromTheName(_ name: String, _ id: String) {
        #expect(AccountID(name: name, taken: []).text == id)
    }

    @Test func takenIDsGetTheFirstFreeNumber() {
        var taken: Set<AccountID> = [AccountID("work")!]
        #expect(AccountID(name: "Work", taken: taken).text == "work-2")
        taken.formUnion([AccountID("work-2")!, AccountID("work-4")!])
        #expect(AccountID(name: "Work", taken: taken).text == "work-3")
    }

    @Test func numbersKeepLongIDsShortEnough() {
        let long = String(repeating: "x", count: 32)
        let id = AccountID(name: long, taken: [AccountID(long)!])
        #expect(id.text == String(repeating: "x", count: 30) + "-2")
    }

    @Test func manyAccountsOfOneNameGetValidIDs() {
        var taken = Set<AccountID>()
        for _ in 0..<120 { taken.insert(AccountID(name: String(repeating: "ab ", count: 20), taken: taken)) }
        #expect(taken.count == 120)
        #expect(taken.allSatisfy { AccountID($0.text) != nil })
    }
}
