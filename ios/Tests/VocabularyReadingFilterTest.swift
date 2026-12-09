// Copyright David Sansome
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import XCTest

class VocabularyReadingFilterTest: XCTestCase {
  func testDirectPrimaryReadingMatch() {
    let matching = ["大": ["だい"], "学": ["がく"]]
    let wrongReading = ["大": ["たい"], "学": ["がく"]]
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "大学",
                                                  readings: ["だいがく"],
                                                  kanjiReadings: matching))
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "大学",
                                                   readings: ["だいがく"],
                                                   kanjiReadings: wrongReading))
  }

  func testMultiplePrimaryReadingsPerKanji() {
    // WaniKani kanji can have multiple primary readings (e.g. 人: じん/にん, 日: にち/じつ).
    let kanji = ["三": ["さん"], "人": ["じん", "にん"], "本": ["ほん"], "日": ["にち", "じつ"]]
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "三人",
                                                  readings: ["さんにん"],
                                                  kanjiReadings: kanji))
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "本日",
                                                  readings: ["ほんじつ"],
                                                  kanjiReadings: kanji))
  }

  func testUnlearnedKanjiDoesNotMatch() {
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "大学",
                                                   readings: ["だいがく"],
                                                   kanjiReadings: ["大": ["だい"]]))
  }

  func testAlternateOrIrregularReadingDoesNotMatch() {
    // 大人 uses irregular reading おとな, not だい + にん.
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "大人",
                                                   readings: ["おとな"],
                                                   kanjiReadings: ["大": ["だい", "たい"],
                                                                   "人": ["じん", "にん"]]))
    // 足 with primary reading そく does not match kun'yomi あし.
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "足",
                                                   readings: ["あし"],
                                                   kanjiReadings: ["足": ["そく"]]))
  }

  func testOkurigana() {
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "食べる",
                                                  readings: ["たべる"],
                                                  kanjiReadings: ["食": ["た"]]))
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "一気に",
                                                  readings: ["いっきに"],
                                                  kanjiReadings: ["一": ["いち"], "気": ["き"]]))
  }

  func testRendaku() {
    // て + かみ -> てがみ
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "手紙",
                                                  readings: ["てがみ"],
                                                  kanjiReadings: ["手": ["て"], "紙": ["かみ"]]))
    // Rendaku is not allowed on the first kanji of a word.
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "紙",
                                                   readings: ["がみ"],
                                                   kanjiReadings: ["紙": ["かみ"]]))
    // は -> ば and ぱ
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "三本",
                                                  readings: ["さんぼん"],
                                                  kanjiReadings: ["三": ["さん"], "本": ["ほん"]]))
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "一本",
                                                  readings: ["いっぽん"],
                                                  kanjiReadings: ["一": ["いち"], "本": ["ほん"]]))
  }

  func testGemination() {
    // がく + こう -> がっこう
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "学校",
                                                  readings: ["がっこう"],
                                                  kanjiReadings: ["学": ["がく"], "校": ["こう"]]))
    // しゅつ + はつ -> しゅっぱつ
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "出発",
                                                  readings: ["しゅっぱつ"],
                                                  kanjiReadings: ["出": ["しゅつ"], "発": ["はつ"]]))
    // じゅう + ふん -> じゅっぷん
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "十分",
                                                  readings: ["じゅっぷん"],
                                                  kanjiReadings: ["十": ["じゅう"], "分": ["ふん"]]))
  }

  func testIterationMark() {
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "人々",
                                                  readings: ["ひとびと"],
                                                  kanjiReadings: ["人": ["ひと"]]))
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "時々",
                                                  readings: ["ときどき"],
                                                  kanjiReadings: ["時": ["とき"]]))
    // Leading 々 with no preceding kanji cannot match.
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "々",
                                                   readings: ["ひと"],
                                                   kanjiReadings: ["人": ["ひと"]]))
  }

  func testKatakanaSmallKeAndWaveDash() {
    // Katakana + prolonged sound mark
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "西ヨーロッパ",
                                                  readings: ["にしよーろっぱ"],
                                                  kanjiReadings: ["西": ["にし"]]))
    // Small ヶ read as か
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "一ヶ月",
                                                  readings: ["いっかげつ"],
                                                  kanjiReadings: ["一": ["いち"], "月": ["げつ"]]))
    // Wave dash prefix/suffix marker ignored
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "〜年来",
                                                  readings: ["ねんらい"],
                                                  kanjiReadings: ["年": ["ねん"], "来": ["らい"]]))
  }

  func testMatchesIfAnyVocabPrimaryReadingMatches() {
    let kanji = ["毎": ["まい"], "日": ["にち", "じつ"]]
    XCTAssertFalse(VocabularyReadingFilter.matches(word: "毎日",
                                                   readings: ["まいび"],
                                                   kanjiReadings: kanji))
    XCTAssertTrue(VocabularyReadingFilter.matches(word: "毎日",
                                                  readings: ["まいび", "まいにち"],
                                                  kanjiReadings: kanji))
  }
}
