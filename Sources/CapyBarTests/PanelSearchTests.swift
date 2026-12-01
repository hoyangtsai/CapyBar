import CapyBarCore
import Foundation

@MainActor
func panelSearchTests() {
    section("PanelSearch")
    let titles = ["iStat Menus", "Raycast", "Dropbox", "1Password", "Bartender — Clock", "Café Notes", "Stats"]
    func names(_ query: String) -> [String] { PanelSearch.matches(query, in: titles).map { titles[$0] } }

    check(names("") == titles, "an empty query keeps every icon in panel order")
    check(names("   ") == titles, "a blank query is empty")
    check(names("ray") == ["Raycast"], "prefix match")
    check(names("RAY") == ["Raycast"], "case is ignored")
    check(names("cafe") == ["Café Notes"], "accents are ignored")
    check(
        names("stat") == ["Stats", "iStat Menus"],
        "a title that starts with the query beats one that contains it")
    check(names("menus") == ["iStat Menus"], "a word inside the title")
    check(names("clock") == ["Bartender — Clock"], "the item label after the app name is searched too")
    check(names("im") == ["iStat Menus"], "initials")
    check(names("pass") == ["1Password"], "letters after a digit")
    check(names("o") == ["Dropbox", "1Password", "Bartender — Clock", "Café Notes"], "ties keep panel order")
    check(names("notes cafe") == ["Café Notes"], "several words: each must appear, in any order")
    check(names("zzz").isEmpty, "no match gives nothing")
    check(PanelSearch.matches("x", in: []).isEmpty, "nothing to search")
}
