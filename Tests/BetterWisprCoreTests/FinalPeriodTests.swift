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
    ("これはテストです。", "これはテストです"),
    ("测试完成。", "测试完成"),
    ("完了．", "完了"),
    ("Он сказал «готово».", "Он сказал «готово»"),
    ("「はい。」", "「はい」"),
    ("He said \"fine\".", "He said \"fine\""),
    ("Сделай так (как я сказал).", "Сделай так (как я сказал)"),
    ("（完了。）", "（完了）"),
    ("これはテストです｡", "これはテストです"),
    ("Er sagte „gut.“", "Er sagte „gut“"),
    ("Всего 20%.", "Всего 20%"),
    ("Курс €5.", "Курс €5"),
])
func finalPeriodRemovalKeepsTheRestOfTheDictation(input: String, expected: String) {
    #expect(StyleFormatter.removingFinalPeriod(from: input) == expected)
}

@Test(arguments: [
    "", " \n", ".", "Привет", "Готово?", "Готово!", "Подожди...", "Подожди…",
    "See you at 5 p.m.", "Версия 2.0", "Версия 2.0.", "Открой example.com.",
    "Первое предложение.\n\nПодпись", "1. Открыть приложение\n2. ",
    "\"See you at 5 p.m.\"", "これで終わり…", "Подожди..", "。",
    "1. Открыть\n2.", "版本 2.0。", "5.", "1． Открыть\n2．",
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
