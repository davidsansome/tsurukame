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
import UIKit

class SubjectDetailsSettingsViewController: SettingsTableViewController, TKMViewController {
  private var model: TableModel?

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  override func settingsDidSync() {
    rerender()
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)

    model.add(section: "Readings")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Use Katakana for Onyomi",
                              subtitle: "Show Onyomi kanji readings in Katakana instead of Hiragana",
                              on: Settings.useKatakanaForOnyomi,
                              switchHandler: useKatakanaForOnyomiSwitchChanged))
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show all kanji readings",
                              subtitle: "Primary reading(s) will be shown in bold",
                              on: Settings.showAllReadings,
                              switchHandler: showAllReadingsSwitchChanged))
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Skip Kanji readings",
                              subtitle: "Kanji have meanings and readings. When this setting is enabled, you will not be quizzed about Kanji readings during lessons and review sessions.",
                              on: Settings.skipKanjiReadings,
                              switchHandler: skipKanjiReadingsSwitchChanged))

    model.add(section: "Details pages")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show stats section",
                              subtitle: "Level, SRS stage, and more",
                              on: Settings.showStatsSection,
                              switchHandler: showStatsSectionChanged))
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show old mnemonics",
                              subtitle: "Include radical mnemonics removed in 2018",
                              on: Settings.showOldMnemonic,
                              switchHandler: showOldMnemonicSwitchChanged))
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Blur context sentences",
                              subtitle: nil,
                              on: Settings.blurContextSentences,
                              switchHandler: blurContextSentencesSwitchChanged))
    if #available(iOS 15.0, *) {
      model.add(SwitchModelItem(style: .subtitle,
                                title: "Show artwork by @AmandaBear",
                                subtitle: "Mnemonic Artwork for Radical Levels 1-10 and Kanji Levels 1-7",
                                on: Settings.showArtwork,
                                switchHandler: showArtworkChanged))

      model.add(SwitchModelItem(style: .subtitle,
                                title: "Show radical mnemonic artwork by WaniKani",
                                subtitle: "Mnemonic artwork for radicals",
                                on: Settings.showRadicalMnemonic,
                                switchHandler: showRadicalMnemonicChanged))
    }

    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show prior level graph until fully completed",
                              subtitle: "When you finish the kanji for a given level, keep showing that level's completion graph until all radicals, kanji, and vocabulary have gotten to Guru or higher",
                              on: Settings.showPreviousLevelGraph,
                              switchHandler: levelGraphSwitchChanged))

    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show visually similar kanji above current level",
                              subtitle: "When this setting is enabled, the Visually Similar Kanji section will show items above your current level. When this is disabled, only visually similar items at or below your current level will be shown.",
                              on: Settings.showSimilarKanjiAboveLevel,
                              switchHandler: visuallySimilarKanjiAboveLevelSwitchChanged))

    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  // MARK: - Switch change handlers

  private func showStatsSectionChanged(_ switchView: UISwitch) {
    Settings.showStatsSection = switchView.isOn
  }

  private func showArtworkChanged(_ switchView: UISwitch) {
    Settings.showArtwork = switchView.isOn
  }

  private func showRadicalMnemonicChanged(_ switchView: UISwitch) {
    Settings.showRadicalMnemonic = switchView.isOn
  }

  private func showOldMnemonicSwitchChanged(_ switchView: UISwitch) {
    Settings.showOldMnemonic = switchView.isOn
  }

  private func blurContextSentencesSwitchChanged(_ switchView: UISwitch) {
    Settings.blurContextSentences = switchView.isOn
  }

  private func useKatakanaForOnyomiSwitchChanged(_ switchView: UISwitch) {
    Settings.useKatakanaForOnyomi = switchView.isOn
  }

  private func showAllReadingsSwitchChanged(_ switchView: UISwitch) {
    Settings.showAllReadings = switchView.isOn
  }

  private func levelGraphSwitchChanged(_ switchView: UISwitch) {
    Settings.showPreviousLevelGraph = switchView.isOn
  }

  private func skipKanjiReadingsSwitchChanged(_ switchView: UISwitch) {
    Settings.skipKanjiReadings = switchView.isOn
  }

  private func visuallySimilarKanjiAboveLevelSwitchChanged(_ switchView: UISwitch) {
    Settings.showSimilarKanjiAboveLevel = switchView.isOn
  }
}
