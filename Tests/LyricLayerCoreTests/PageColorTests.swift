import Foundation
import LyricLayerCore
import Testing

@Test func pageColorsUseThePathWithoutSavingCredentialsOrQueryParameters() throws {
    let page = try #require(ColorTarget.page("https://name:password@Example.org:443/maps/overview?token=secret#section"))
    let samePage = try #require(ColorTarget.page("https://example.org/maps/overview"))
    let otherPage = try #require(ColorTarget.page("https://example.org/maps/details"))
    #expect(page == samePage)
    #expect(page != otherPage)
    #expect(page.id == "page:https://example.org/maps/overview")
    #expect(ColorTarget.page("https://example.org") == ColorTarget.page("https://example.org/"))
    #expect(ColorTarget.page("https://example.org:8443/maps/West%20Coast")?.id ==
            "page:https://example.org:8443/maps/West%20Coast")
    #expect(ColorTarget.page("chrome://settings") == nil)
    #expect(ColorTarget.page("file:///private/example") == nil)
}

@Test func saveAsKeepsPriorChoicesAndPersistsIndependentPageDefaults() throws {
    let map = try #require(ColorTarget.page("https://example.org/map"))
    let notes = try #require(ColorTarget.page("https://example.org/notes"))
    let browser = ColorTarget.app(id: "com.google.Chrome", name: "Chrome")
    let mint = TextColor(red: 0.4, green: 0.9, blue: 0.65)
    let amber = TextColor(red: 0.9, green: 0.6, blue: 0.2)

    var rules = PageColorPreferences()
    rules.enabledBrowsers.insert("com.google.Chrome")
    var appRule = PageColorRule(target: browser)
    _ = appRule.saveAs(name: "Amber", color: amber)
    rules.rules[browser.id] = appRule

    var mapRule = PageColorRule(target: map)
    let original = mapRule.saveAs(name: "Mint", color: mint)
    let additional = mapRule.saveAs(name: "Amber", color: amber)
    rules.rules[map.id] = mapRule
    #expect(rules.color(for: map, app: browser)?.id == original)
    #expect(rules.color(for: notes, app: browser)?.color == amber)

    mapRule.defaultID = additional
    rules.rules[map.id] = mapRule
    let restored = try JSONDecoder().decode(PageColorPreferences.self, from: JSONEncoder().encode(rules))
    #expect(restored == rules)
    #expect(restored.color(for: map, app: browser)?.id == additional)
    #expect(restored.rules[map.id]?.choices.count == 2)

    mapRule.delete(additional)
    rules.rules[map.id] = mapRule
    #expect(rules.color(for: map, app: browser)?.id == appRule.defaultID)
    #expect(rules.color(for: map, app: nil) == nil)
    #expect(rules.rules[map.id]?.choices.map(\.id) == [original])
}
