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

import Foundation

/// Matches vocabulary readings against each component kanji's primary readings, accounting for
/// okurigana, katakana, iteration marks (々), rendaku (sequential voicing), and gemination (っ).
enum VocabularyReadingFilter {
  /// A piece of the expected reading of a word.
  private struct ReadingSegment {
    /// Candidate hiragana readings for this piece.
    let texts: [String]
    /// Only kanji readings can change their sound (rendaku, gemination).
    let isKanji: Bool
  }

  /// First kana of a kanji reading (when it is not the start of the word) -> its voiced forms.
  private static let voicedForms: [Character: [Character]] = [
    "か": ["が"], "き": ["ぎ"], "く": ["ぐ"], "け": ["げ"], "こ": ["ご"],
    "さ": ["ざ"], "し": ["じ"], "す": ["ず"], "せ": ["ぜ"], "そ": ["ぞ"],
    "た": ["だ"], "ち": ["ぢ"], "つ": ["づ"], "て": ["で"], "と": ["ど"],
    "は": ["ば", "ぱ"], "ひ": ["び", "ぴ"], "ふ": ["ぶ", "ぷ"], "へ": ["べ", "ぺ"], "ほ": ["ぼ", "ぽ"],
    "ば": ["ぱ"], "び": ["ぴ"], "ぶ": ["ぷ"], "べ": ["ぺ"], "ぼ": ["ぽ"],
  ]

  /// Sounds that can follow a geminated (small っ) kanji reading.
  private static let geminationFollowers =
    Set("かきくけこさしすせそたちつてとはひふへほばびぶべぼぱぴぷぺぽ")

  /// Returns true when every kanji in `word` is present in `kanjiReadings` (with at least one
  /// primary reading) and at least one reading in `readings` can be constructed from those primary
  /// readings.
  static func matches(word: String,
                      readings: [String],
                      kanjiReadings: [String: [String]]) -> Bool {
    guard let segments = readingSegments(of: word, kanjiReadings: kanjiReadings) else {
      return false
    }
    return readings.contains(where: { readingMatches(Substring($0), segments: segments) })
  }

  /// Builds the expected reading of `word` piece by piece: kanji use their learned primary
  /// readings, hiragana (okurigana) are kept as-is, and katakana are converted to hiragana.
  /// Returns nil when the word has a kanji that is not learned or a character that cannot be read.
  private static func readingSegments(of word: String,
                                      kanjiReadings: [String: [String]]) -> [ReadingSegment]? {
    var segments: [ReadingSegment] = []
    var lastKanjiReadings: [String]?

    for character in word {
      if character == "々" {
        // Iteration mark: repeats the readings of the previous kanji.
        guard let readings = lastKanjiReadings, !readings.isEmpty else { return nil }
        segments.append(ReadingSegment(texts: readings, isKanji: true))
      } else if let readings = kanjiReadings[String(character)], !readings.isEmpty {
        segments.append(ReadingSegment(texts: readings, isKanji: true))
        lastKanjiReadings = readings
      } else if let kana = hiragana(from: character) {
        segments.append(ReadingSegment(texts: [kana], isKanji: false))
      } else if character == "〜" || character == "～" {
        // Wave dash used to mark prefixes and suffixes: it has no reading.
        continue
      } else {
        return nil
      }
    }

    return segments
  }

  private static func hiragana(from character: Character) -> String? {
    guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
      return nil
    }

    switch scalar.value {
    case 0x3041 ... 0x3096: // Hiragana
      return String(character)
    case 0x30FC: // Prolonged sound mark, readings keep it as-is
      return "ー"
    case 0x30F5, 0x30F6: // Small ka / ke (e.g. 一ヶ月), read as "か"
      return "か"
    case 0x30A1 ... 0x30F4: // Katakana
      return Unicode.Scalar(scalar.value - 0x60).map { String(Character($0)) }
    default:
      return nil
    }
  }

  /// Whether `reading` can be produced by reading `segments` in order, allowing:
  /// - Rendaku: the first kana of a kanji reading can be voiced when it is not at the start of the
  ///   word (て + かみ -> てがみ).
  /// - Gemination: a kanji reading ending in く, き, つ, ち (or じゅう) can become っ before a
  ///   k, s, t, h, b or p sound (がく + こう -> がっこう, しゅつ + はつ -> しゅっぱつ).
  private static func readingMatches(_ reading: Substring,
                                     segments: [ReadingSegment],
                                     index: Int = 0) -> Bool {
    guard index < segments.count else {
      return reading.isEmpty
    }

    let segment = segments[index]
    var forms = segment.texts

    if segment.isKanji, index > 0 {
      for text in segment.texts {
        if let first = text.first, let voiced = voicedForms[first] {
          forms += voiced.map { String($0) + text.dropFirst() }
        }
      }
    }

    if segment.isKanji, index + 1 < segments.count,
       segments[index + 1].texts.contains(where: {
         $0.first.map(geminationFollowers.contains) == true
       }) {
      forms += forms.compactMap { geminatedForm(of: $0) }
    }

    for form in forms where reading.hasPrefix(form) {
      if readingMatches(reading.dropFirst(form.count), segments: segments, index: index + 1) {
        return true
      }
    }

    return false
  }

  private static func geminatedForm(of form: String) -> String? {
    if form.hasSuffix("じゅう") {
      return String(form.dropLast()) + "っ"
    }
    guard let last = form.last, "くきつち".contains(last) else {
      return nil
    }
    return String(form.dropLast()) + "っ"
  }
}
