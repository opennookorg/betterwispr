import BetterWisprCore
import Foundation
import Testing

@Test(arguments: [
    ("Привет, как дела. Всё хорошо.", "Привет, как дела. Всё хорошо"),
    ("Hello, world. See you tomorrow.", "Hello, world. See you tomorrow"),
    ("Bonjour, tout le monde.", "Bonjour, tout le monde"),
    ("Первый абзац.\n\nПоследний абзац.", "Первый абзац.\n\nПоследний абзац"),
    ("Готово. \n", "Готово \n"),
    ("Встречаемся в 5.", "Встречаемся в 5"),
    ("1. Открыть приложение\n2. Войти.", "1. Открыть приложение\n2. Войти"),
])
func finalPeriodRemovalKeepsTheRestOfTheDictation(input: String, expected: String) {
    #expect(StyleFormatter.removingFinalPeriod(from: input) == expected)
}

@Test(arguments: [
    "", " \n", ".", "Привет", "Готово?", "Готово!", "Подожди...", "Подожди…",
    "See you at 5 p.m.", "Версия 2.0", "Открой example.com.",
    "Первое предложение.\n\nПодпись", "1. Открыть приложение\n2. ",
])
func finalPeriodRemovalPreservesOtherEndings(input: String) {
    #expect(StyleFormatter.removingFinalPeriod(from: input) == input)
}

@Test func finalPeriodSettingDefaultsOffAndSurvivesSaving() throws {
    #expect(!AppSettings().removeFinalPeriod)
    let encoded = try JSONEncoder().encode(AppSettings())
    var fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    fields.removeValue(forKey: "removeFinalPeriod")
    let legacy = try JSONSerialization.data(withJSONObject: fields)
    #expect(try !JSONDecoder().decode(AppSettings.self, from: legacy).removeFinalPeriod)
    var settings = AppSettings()
    settings.removeFinalPeriod = true
    let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored.removeFinalPeriod)
    #expect(restored == settings)
}
