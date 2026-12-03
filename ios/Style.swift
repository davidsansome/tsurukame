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
import WaniKaniAPI

private func UIColorFromHex(_ hexColor: Int32) -> UIColor {
  let red = CGFloat((hexColor & 0xFF0000) >> 16) / 255
  let green = CGFloat((hexColor & 0x00FF00) >> 8) / 255
  let blue = CGFloat(hexColor & 0x0000FF) / 255
  return UIColor(red: red, green: green, blue: blue, alpha: 1.0)
}

private func AdaptiveColor(light: UIColor, dark: UIColor) -> UIColor {
  if #available(iOS 13, *) {
    return UIColor { (tc: UITraitCollection) -> UIColor in
      if tc.userInterfaceStyle == .dark {
        return dark
      } else {
        return light
      }
    }
  } else {
    return light
  }
}

private func AdaptiveColorHex(light: Int32, dark: Int32) -> UIColor {
  AdaptiveColor(light: UIColorFromHex(light), dark: UIColorFromHex(dark))
}

// The colours, type and shapes here follow the "Orizuru" visual refresh. The design mocks for every
// screen, in light and dark mode, are at https://claude.ai/artifact/EzDD4prsDfKNsdXy5Bfifb
@objc
class TKMStyle: NSObject {
  // MARK: - Shadows

  @objc class func addShadowToView(_ view: UIView, offset: Float, opacity: Float, radius: Float) {
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOffset = CGSize(width: 0.0, height: Double(offset))
    view.layer.shadowOpacity = opacity
    view.layer.shadowRadius = CGFloat(radius)
    view.clipsToBounds = false
  }

  // MARK: - WaniKani colors and gradients

  // Shu (vermilion) — the red crown of the tanchō crane. The app's single accent colour.
  static let defaultTintColor = AdaptiveColorHex(light: 0xC8402B, dark: 0xD9533D)

  // Subject colours are flat (both "gradient" stops are the same) and deep enough for white
  // text at 5:1 or better.
  static let radicalColor1 = AdaptiveColorHex(light: 0x2B6CB0, dark: 0x2A64A3)
  static let radicalColor2 = radicalColor1
  static let kanjiColor1 = AdaptiveColorHex(light: 0xB8346B, dark: 0xA82E62)
  static let kanjiColor2 = kanjiColor1
  static let vocabularyColor1 = AdaptiveColorHex(light: 0x74409F, dark: 0x6A3A96)
  static let vocabularyColor2 = vocabularyColor1
  static let lockedColor1 = UIColorFromHex(0x5F574B)
  static let lockedColor2 = lockedColor1
  // Tiles for subjects that are locked, in lists where burned subjects are drawn in ink.
  static let lockedTileColor = AdaptiveColorHex(light: 0x8F8474, dark: 0x5F574B)
  // The review prompt strip: ink for readings, paper for meanings. In dark mode the paper is
  // near-black, so readings flip to light paper to stay clearly distinct from meanings.
  static let readingColor1 = AdaptiveColorHex(light: 0x1F1D1A, dark: 0xE6DFD1)
  static let readingColor2 = readingColor1
  static let readingTextColor = AdaptiveColorHex(light: 0xF5EFE3, dark: 0x1F1D1A)
  static let meaningColor1 = Color.background
  static let meaningColor2 = meaningColor1

  static let explosionColor1 = UIColor(red: 247.0 / 255, green: 181.0 / 255, blue: 74.0 / 255,
                                       alpha: 1.0)
  static let explosionColor2 = UIColor(red: 230.0 / 255, green: 57.0 / 255, blue: 91.0 / 255,
                                       alpha: 1.0)

  static var radicalGradient: [CGColor] { [radicalColor1.cgColor, radicalColor2.cgColor] }
  static var kanjiGradient: [CGColor] { [kanjiColor1.cgColor, kanjiColor2.cgColor] }
  static var vocabularyGradient: [CGColor] { [vocabularyColor1.cgColor, vocabularyColor2.cgColor] }
  static var lockedGradient: [CGColor] { [lockedColor1.cgColor, lockedColor2.cgColor] }
  static var readingGradient: [CGColor] { [readingColor1.cgColor, readingColor2.cgColor] }
  static var meaningGradient: [CGColor] { [meaningColor1.cgColor, meaningColor2.cgColor] }

  class func color(forSRSStageCategory srsStageCategory: SRSStageCategory,
                   palette: SRSColorPalette = Settings.srsColorPalette) -> UIColor {
    switch palette {
    case .waniKani:
      switch srsStageCategory {
      case .apprentice:
        return AdaptiveColorHex(light: 0xB8346B, dark: 0xE0678F)
      case .guru:
        return AdaptiveColorHex(light: 0x74409F, dark: 0xB083D6)
      case .master:
        return AdaptiveColorHex(light: 0x2F55B5, dark: 0x7D98E0)
      case .enlightened:
        return AdaptiveColorHex(light: 0x2F7FB5, dark: 0x6FB3E0)
      case .burned:
        return AdaptiveColorHex(light: 0x3A3631, dark: 0xF2ECDF)
      }
    case .progression:
      switch srsStageCategory {
      case .apprentice:
        return AdaptiveColorHex(light: 0xC83E32, dark: 0xEC6F63)
      case .guru:
        return AdaptiveColorHex(light: 0xC75B12, dark: 0xF08C42)
      case .master:
        return AdaptiveColorHex(light: 0x9A7209, dark: 0xE5B83B)
      case .enlightened:
        return AdaptiveColorHex(light: 0x2A7D46, dark: 0x5CC47E)
      case .burned:
        return AdaptiveColorHex(light: 0x3A3631, dark: 0xF2ECDF)
      }
    case .colorblindSafe:
      switch srsStageCategory {
      case .apprentice:
        return AdaptiveColorHex(light: 0xC44B1A, dark: 0xF07D4F)
      case .guru:
        return AdaptiveColorHex(light: 0xB07B00, dark: 0xEBB83D)
      case .master:
        return AdaptiveColorHex(light: 0x007C67, dark: 0x42C2A8)
      case .enlightened:
        return AdaptiveColorHex(light: 0x1B5E9C, dark: 0x66A8E8)
      case .burned:
        return AdaptiveColorHex(light: 0x3A3631, dark: 0xF2ECDF)
      }
    case .ocean:
      switch srsStageCategory {
      case .apprentice:
        return AdaptiveColorHex(light: 0x1F8A70, dark: 0x4CC9A9)
      case .guru:
        return AdaptiveColorHex(light: 0x167B8C, dark: 0x4BBAD0)
      case .master:
        return AdaptiveColorHex(light: 0x2563A8, dark: 0x68A4EB)
      case .enlightened:
        return AdaptiveColorHex(light: 0x35459C, dark: 0x8494EB)
      case .burned:
        return AdaptiveColorHex(light: 0x3A3631, dark: 0xF2ECDF)
      }
    case .monochrome:
      switch srsStageCategory {
      case .apprentice:
        return AdaptiveColorHex(light: 0x8E8475, dark: 0x8A8173)
      case .guru:
        return AdaptiveColorHex(light: 0x736A5D, dark: 0xA3998A)
      case .master:
        return AdaptiveColorHex(light: 0x575046, dark: 0xBFB6A6)
      case .enlightened:
        return AdaptiveColorHex(light: 0x3E3932, dark: 0xDAD2C3)
      case .burned:
        return AdaptiveColorHex(light: 0x1F1D1A, dark: 0xF2ECDF)
      }
    }
  }

  // For filled shapes with white text on top. Unlike color(forSRSStageCategory:), which lightens
  // in dark mode so it reads as text on a dark background, these stay deep in both modes.
  class func fillColor(forSRSStageCategory srsStageCategory: SRSStageCategory,
                       palette: SRSColorPalette = Settings.srsColorPalette) -> UIColor {
    switch palette {
    case .waniKani:
      switch srsStageCategory {
      case .apprentice:
        return UIColorFromHex(0xB8346B)
      case .guru:
        return UIColorFromHex(0x74409F)
      case .master:
        return UIColorFromHex(0x2F55B5)
      case .enlightened:
        return UIColorFromHex(0x2F7FB5)
      case .burned:
        return UIColorFromHex(0x3A3631)
      }
    case .progression:
      switch srsStageCategory {
      case .apprentice:
        return UIColorFromHex(0xC83E32)
      case .guru:
        return UIColorFromHex(0xC75B12)
      case .master:
        return UIColorFromHex(0x9A7209)
      case .enlightened:
        return UIColorFromHex(0x2A7D46)
      case .burned:
        return UIColorFromHex(0x3A3631)
      }
    case .colorblindSafe:
      switch srsStageCategory {
      case .apprentice:
        return UIColorFromHex(0xC44B1A)
      case .guru:
        return UIColorFromHex(0xB07B00)
      case .master:
        return UIColorFromHex(0x007C67)
      case .enlightened:
        return UIColorFromHex(0x1B5E9C)
      case .burned:
        return UIColorFromHex(0x3A3631)
      }
    case .ocean:
      switch srsStageCategory {
      case .apprentice:
        return UIColorFromHex(0x1F8A70)
      case .guru:
        return UIColorFromHex(0x167B8C)
      case .master:
        return UIColorFromHex(0x2563A8)
      case .enlightened:
        return UIColorFromHex(0x35459C)
      case .burned:
        return UIColorFromHex(0x3A3631)
      }
    case .monochrome:
      switch srsStageCategory {
      case .apprentice:
        return UIColorFromHex(0x7A7163)
      case .guru:
        return UIColorFromHex(0x635B50)
      case .master:
        return UIColorFromHex(0x4E473E)
      case .enlightened:
        return UIColorFromHex(0x3A352E)
      case .burned:
        return UIColorFromHex(0x1F1D1A)
      }
    }
  }

  class func color2(forSubjectType subjectType: TKMSubject.TypeEnum) -> UIColor {
    switch subjectType {
    case .radical:
      return radicalColor2
    case .kanji:
      return kanjiColor2
    case .vocabulary:
      return vocabularyColor2
    default:
      fatalError()
    }
  }

  class func gradient(forAssignment assignment: TKMAssignment) -> [CGColor] {
    switch assignment.subjectType {
    case .radical:
      return radicalGradient
    case .kanji:
      return kanjiGradient
    case .vocabulary:
      return vocabularyGradient
    default:
      fatalError()
    }
  }

  // The size of a subject on the review screen: its base size scaled by the font size setting, and
  // larger on iPad and Mac. Other screens that show a subject large don't go bigger than this.
  class func reviewSubjectFontSize(baseSize: CGFloat = 60) -> CGFloat {
    let idiom = UIDevice.current.userInterfaceIdiom
    let isLargeIdiom = idiom == .pad || idiom == .mac || Metrics.isMac
    let idiomScale: CGFloat = isLargeIdiom ? 2.5 : 1
    return baseSize * idiomScale * CGFloat(Settings.fontSize)
  }

  class func gradient(forSubject subject: TKMSubject) -> [CGColor] {
    if subject.hasRadical {
      return radicalGradient
    } else if subject.hasKanji {
      return kanjiGradient
    } else if subject.hasVocabulary {
      return vocabularyGradient
    }
    return []
  }

  // MARK: - Japanese fonts

  static let japaneseFontName = "HiraginoSans-W3"
  static let japaneseFontNameBold = "HiraginoSans-W6"

  // MARK: - Adaptive layout metrics

  enum Metrics {
    static let maxReadableWidth: CGFloat = 720
    static let readableWidthThreshold: CGFloat = 760
    static let maxButtonWidth: CGFloat = 380

    static var isMac: Bool {
      #if targetEnvironment(macCatalyst)
        return true
      #else
        return ProcessInfo.processInfo.isiOSAppOnMac
      #endif
    }

    static var deviceModelName: String {
      isMac ? "Mac" : UIDevice.current.model
    }

    static func isWideLayout(for traitCollection: UITraitCollection) -> Bool {
      traitCollection.horizontalSizeClass == .regular
    }

    static func configureReadableWidth(for tableView: UITableView) {
      tableView.cellLayoutMarginsFollowReadableWidth = true
    }

    static func configureAdaptiveTable(_ tableView: UITableView) {
      configureReadableWidth(for: tableView)
      tableView.sectionHeaderHeight = UITableView.automaticDimension
      tableView.estimatedSectionHeaderHeight = 44
      tableView.sectionFooterHeight = UITableView.automaticDimension
      tableView.estimatedSectionFooterHeight = 44
    }

    static func updateReadableMargins(for tableView: UITableView) {
      let safeWidth = tableView.safeAreaLayoutGuide.layoutFrame.width
      guard safeWidth > 0 else { return }

      var margins = tableView.directionalLayoutMargins
      if safeWidth > readableWidthThreshold {
        let targetInset = floor((safeWidth - maxReadableWidth) / 2)
        if abs(margins.leading - targetInset) > 0.5 || abs(margins.trailing - targetInset) > 0.5 {
          margins.leading = targetInset
          margins.trailing = targetInset
          tableView.directionalLayoutMargins = margins
        }
      } else if margins.leading > 20 || margins.trailing > 20 {
        let defaultInset: CGFloat = safeWidth >= 414 ? 20 : 16
        margins.leading = defaultInset
        margins.trailing = defaultInset
        tableView.directionalLayoutMargins = margins
      }
    }
  }

  // MARK: - Dark mode aware UI colors

  enum Color {
    // Washi paper and sumi ink. Dark mode swaps them for warm near-black and off-white.
    static let background = AdaptiveColorHex(light: 0xF5EFE3, dark: 0x161512)
    static let cellBackground = AdaptiveColorHex(light: 0xFFFCF6, dark: 0x211F1B)
    static let separator = AdaptiveColorHex(light: 0xEEE6D6, dark: 0x2C2924)
    static let cardBorder = AdaptiveColorHex(light: 0xE6DCC9, dark: 0x2E2B26)
    static let label = AdaptiveColorHex(light: 0x1F1D1A, dark: 0xF2ECDF)
    static let grey33 = AdaptiveColorHex(light: 0x5F574B, dark: 0xABA290)
    static let grey66 = AdaptiveColorHex(light: 0xB9AE99, dark: 0x6E665A)
    static let grey80 = AdaptiveColorHex(light: 0xE0D5C1, dark: 0x3A3630)
    static let accent = TKMStyle.defaultTintColor
    // Night indigo, used behind the waves on the home screen's Reviews card.
    static let night = UIColorFromHex(0x1B2740)
    static let onNight = UIColorFromHex(0xF5EFE3)
    static let onNightSecondary = UIColorFromHex(0xC9C1B1)

    // Markup colors for mnemonics (matching WaniKani web colors)
    static let markupRadicalForeground = UIColor.white
    static let markupRadicalBackground = AdaptiveColorHex(light: 0x0093DD, dark: 0x0077B3)
    static let markupKanjiForeground = UIColor.white
    static let markupKanjiBackground = AdaptiveColorHex(light: 0xDD0093, dark: 0xB20077)
    static let markupVocabularyForeground = UIColor.white
    static let markupVocabularyBackground = AdaptiveColorHex(light: 0x9300DD, dark: 0x7600B0)

    static var placeholderText: UIColor {
      if #available(iOS 13.0, *) {
        return UIColor.placeholderText
      }
      return UIColor(red: 0, green: 0, blue: 0.0980392, alpha: 0.22)
    }
  }

  // Wrapper around UITraitCollection.performAsCurrent that just does nothing
  // on iOS < 13.
  class func withTraitCollection(_ tc: UITraitCollection, f: () -> Void) {
    if #available(iOS 13.0, *) {
      tc.performAsCurrent {
        f()
      }
    } else {
      f()
    }
  }
}
