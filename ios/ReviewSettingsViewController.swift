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

class ReviewSettingsViewController: SettingsTableViewController, TKMViewController {
  private var services: TKMServices!
  private var model: TableModel?
  private var reviewItemsLimitSelector: IndexPath!
  private var groupMeaningReadingIndexPath: IndexPath?
  private var nonBackToBackBatchSizeIndexPath: IndexPath?
  private var ankiModeTaskTypeIndexPath: IndexPath?
  private var ankiModeCombineReadingMeaningIndexPath: IndexPath?

  func setup(services: TKMServices) {
    self.services = services
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    rerender()
  }

  override func settingsDidSync() {
    rerender()
  }

  private func rerender() {
    // Ensure combine option is disabled if task type is not "both"
    if Settings.ankiModeTaskType != .both {
      Settings.ankiModeCombineReadingMeaning = false
    }

    let model = MutableTableModel(tableView: tableView)

    model.add(section: "Review session")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Review items in batches",
                              subtitle: "Limit the number of items in review sessions",
                              on: Settings
                                .reviewItemsLimitEnabled) { [unowned self] in
        reviewItemsLimitSwitchChanged($0)
      })
    reviewItemsLimitSelector = model.add(BasicModelItem(style: .value1,
                                                        title: "Batch size",
                                                        subtitle: "\(Settings.reviewItemsLimit.description)",
                                                        accessoryType: .disclosureIndicator) {
                                           [unowned self] in self.didTapReviewItemsLimit()
                                         },
                                         hidden: !Settings
                                           .reviewItemsLimitEnabled)

    model.add(BasicModelItem(style: .value1,
                             title: "Leech threshold",
                             subtitle: leechThresholdValueText,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .didTapLeechThreshold()
      })

    model.add(section: "Order")
    model.add(BasicModelItem(style: .value1,
                             title: "Order",
                             subtitle: reviewOrderValueText,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .didTapReviewOrder()
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Back-to-back",
                              subtitle: "Group meaning and reading together",
                              on: Settings
                                .groupMeaningReading) { [unowned self] in
        groupMeaningReadingSwitchChanged($0)
      })
    groupMeaningReadingIndexPath = model.add(BasicModelItem(style: .value1,
                                                            title: "Back-to-back order",
                                                            subtitle: taskOrderValueText,
                                                            accessoryType: .disclosureIndicator) { [
                                               unowned self
                                             ] in
                                               self.didTapTaskOrder()
                                             },
                                             hidden:!Settings
                                               .groupMeaningReading)
    nonBackToBackBatchSizeIndexPath = model.add(BasicModelItem(style: .value1,
                                                               title: "Reviews between meaning & reading",
                                                               subtitle: "\(Settings.reviewBatchSize.description)",
                                                               accessoryType: .disclosureIndicator) {
                                                  [unowned self] in self.didTapReviewBatchSize()
                                                },
                                                hidden: Settings.groupMeaningReading)
    model.add(BasicModelItem(style: .value1,
                             title: "Repeat incorrect answers",
                             subtitle: incorrectAnswerReturnDelayValueText,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .didTapIncorrectAnswerReturnDelay()
      })

    model.add(section: "Display")
    model.add(BasicModelItem(style: .value1,
                             title: "SRS level indicator",
                             subtitle: Settings.srsLevelIndicatorStyle.description,
                             accessoryType: .disclosureIndicator) { [unowned self] in
        self.didTapSRSLevelIndicator()
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "WaniKani level indicator",
                              subtitle: "Show each item's WaniKani level during reviews",
                              on: Settings.showWaniKaniLevelIndicator) {
        Settings.showWaniKaniLevelIndicator = $0.isOn
      })
    model.add(BasicModelItem(style: .default,
                             title: "Fonts",
                             subtitle: nil,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .didTapFonts()
      })
    model.add(BasicModelItem(style: .value1,
                             title: "Font size",
                             subtitle: fontSizeValueText,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .fontSizeChanged()
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show minutes for next level-up review",
                              subtitle: nil,
                              on: Settings
                                .showMinutesForNextLevelUpReview) { [unowned self] in
        showMinutesForNextLevelUpReview($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show review accuracy",
                              subtitle: "The percentage of correct answers shown while reviewing",
                              on: Settings.showReviewAccuracy) {
        Settings.showReviewAccuracy = $0.isOn
      })
    #if !targetEnvironment(macCatalyst)
      if !ProcessInfo.processInfo.isiOSAppOnMac {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let supportsLiveActivities: Bool
        if isPad {
          if #available(iOS 17.0, *) { supportsLiveActivities = true }
          else { supportsLiveActivities = false }
        } else {
          if #available(iOS 16.2, *) { supportsLiveActivities = true }
          else { supportsLiveActivities = false }
        }
        if supportsLiveActivities, #available(iOS 16.2, *) {
          let subtitle = isPad
            ? "Show progress on the Lock Screen"
            : "Show progress on the Lock Screen and Dynamic Island"
          model.add(SwitchModelItem(style: .subtitle,
                                    title: "Live Activity",
                                    subtitle: subtitle,
                                    on: Settings.reviewLiveActivity) { [unowned self] in
              reviewLiveActivitySwitchChanged($0)
            })
        }
      }
    #endif

    model.add(section: "Answers & marking")
    if !TKMStyle.Metrics.isMac {
      model.add(SwitchModelItem(style: .subtitle,
                                title: "Switch to Japanese keyboard",
                                subtitle: "Automatically switch to a Japanese keyboard to type reading answers",
                                on: Settings
                                  .autoSwitchKeyboard) { [unowned self] in
          autoSwitchKeyboardSwitchChanged($0)
        })
    }
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Reveal answer automatically",
                              subtitle: nil,
                              on: Settings
                                .showAnswerImmediately) { [unowned self] in
        showAnswerImmediatelySwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Reveal full answer",
                              subtitle: "Instead of hiding behind a 'Show more information' button",
                              on: Settings
                                .showFullAnswer) { [unowned self] in showFullAnswerSwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Exact match",
                              subtitle: "Requires typing in answers exactly correct",
                              on: Settings
                                .exactMatch) { [unowned self] in exactMatchSwitchChanged($0) })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Allow cheating",
                              subtitle: "Ignore Typos and Add Synonym",
                              on: Settings
                                .enableCheats) { [unowned self] in enableCheatsSwitchChanged($0) })
    model.add(SwitchModelItem(style: .default,
                              title: "Allow skipping",
                              subtitle: nil,
                              on: Settings
                                .allowSkippingReviews) { [unowned self] in
        allowSkippingReviewsSwitchChanged($0)
      })

    model.add(SwitchModelItem(style: .subtitle,
                              title: "Minimize review penalty",
                              subtitle:
                              "Treat reviews answered incorrect multiple times as if answered incorrect once",
                              on: Settings
                                .minimizeReviewPenalty) { [unowned self] in
        minimizeReviewPenaltySwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Anki mode",
                              subtitle: "Do reviews without typing answers",
                              on: Settings.ankiMode) { [unowned self] in ankiModeSwitchChanged($0)
      })

    ankiModeTaskTypeIndexPath = model.add(BasicModelItem(style: .value1,
                                                         title: "Anki mode applies to",
                                                         subtitle: Settings.ankiModeTaskType
                                                           .description,
                                                         accessoryType: .disclosureIndicator) {
                                            [unowned self] in self.didTapAnkiModeTaskType()
                                          },
                                          hidden: !Settings.ankiMode)

    let ankiModeCombineReadingMeaning = SwitchModelItem(style: .subtitle,
                                                        title: "Combine Reading + Meaning",
                                                        subtitle: "Only one review for reading and meaning with Anki mode enabled",
                                                        on: Settings
                                                          .ankiModeCombineReadingMeaning) { [
      unowned self
    ] in
      ankiModeCombineReadingMeaningSwitchChanged($0)
    }
    ankiModeCombineReadingMeaningIndexPath = model.add(ankiModeCombineReadingMeaning,
                                                       hidden: !Settings.ankiMode || Settings
                                                         .ankiModeTaskType != .both)

    model.add(section: "Audio")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Play audio automatically",
                              subtitle: "When you answer correctly",
                              on: Settings
                                .playAudioAutomatically) { [unowned self] in
        playAudioAutomaticallySwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Interrupt background audio",
                              subtitle: "When answer is played automatically",
                              on: Settings
                                .interruptBackgroundAudio) { [unowned self] in
        interruptBackgroundAudioSwitchChanged($0)
      })
    model.add(BasicModelItem(style: .default,
                             title: "Offline audio",
                             subtitle: nil,
                             accessoryType: .disclosureIndicator) { [unowned self] in self
        .didTapOfflineAudio()
      })

    model.add(section: "Animations")
    model.add(SwitchModelItem(style: .default,
                              title: "Particle explosion",
                              subtitle: nil,
                              on: Settings
                                .animateParticleExplosion) { [unowned self] in
        animateParticleExplosionSwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .default,
                              title: "Level up popup",
                              subtitle: nil,
                              on: Settings
                                .animateLevelUpPopup) { [unowned self] in
        animateLevelUpPopupSwitchChanged($0)
      })
    model.add(SwitchModelItem(style: .default,
                              title: "+1",
                              subtitle: nil,
                              on: Settings
                                .animatePlusOne) { [unowned self] in animatePlusOneSwitchChanged($0)
      })

    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.ReviewSettings(segue) {
    case .fonts:
      let vc = segue.destination as! FontsViewController
      vc.setup(services: services)

    case .offlineAudio:
      let vc = segue.destination as! OfflineAudioViewController
      vc.setup(services: services)

    default:
      break
    }
  }

  // MARK: - Text rendering

  private var reviewOrderValueText: String {
    Settings.reviewOrder.description
  }

  private var taskOrderValueText: String {
    Settings.meaningFirst ? "Meaning first" : "Reading first"
  }

  private var leechThresholdValueText: String {
    Settings.leechThreshold.description
  }

  private var incorrectAnswerReturnDelayValueText: String {
    incorrectAnswerReturnDelayName(Settings.incorrectAnswerReturnDelay)
  }

  private var fontSizeValueText: String {
    if Settings.fontSize != 0.0 {
      return "\(Int(Settings.fontSize * 100))%"
    }
    return ""
  }

  // MARK: - Switch change handlers

  private func animateParticleExplosionSwitchChanged(_ switchView: UISwitch) {
    Settings.animateParticleExplosion = switchView.isOn
  }

  private func animateLevelUpPopupSwitchChanged(_ switchView: UISwitch) {
    Settings.animateLevelUpPopup = switchView.isOn
  }

  private func animatePlusOneSwitchChanged(_ switchView: UISwitch) {
    Settings.animatePlusOne = switchView.isOn
  }

  private func groupMeaningReadingSwitchChanged(_ switchView: UISwitch) {
    Settings.groupMeaningReading = switchView.isOn
    if let groupMeaningReadingIndexPath = groupMeaningReadingIndexPath {
      model?.setIndexPath(groupMeaningReadingIndexPath, hidden: !switchView.isOn)
    }
    if let nonBackToBackBatchSizeIndexPath = nonBackToBackBatchSizeIndexPath {
      model?.setIndexPath(nonBackToBackBatchSizeIndexPath, hidden: switchView.isOn)
    }
  }

  private func reviewItemsLimitSwitchChanged(_ switchView: UISwitch) {
    Settings.reviewItemsLimitEnabled = switchView.isOn
    model?.setIndexPath(reviewItemsLimitSelector, hidden: !switchView.isOn)
  }

  private func showAnswerImmediatelySwitchChanged(_ switchView: UISwitch) {
    Settings.showAnswerImmediately = switchView.isOn
  }

  private func showFullAnswerSwitchChanged(_ switchView: UISwitch) {
    Settings.showFullAnswer = switchView.isOn
  }

  private func allowSkippingReviewsSwitchChanged(_ switchView: UISwitch) {
    Settings.allowSkippingReviews = switchView.isOn
  }

  private func minimizeReviewPenaltySwitchChanged(_ switchView: UISwitch) {
    Settings.minimizeReviewPenalty = switchView.isOn
  }

  private func exactMatchSwitchChanged(_ switchView: UISwitch) {
    Settings.exactMatch = switchView.isOn
  }

  private func enableCheatsSwitchChanged(_ switchView: UISwitch) {
    Settings.enableCheats = switchView.isOn
  }

  private func showMinutesForNextLevelUpReview(_ switchView: UISwitch) {
    Settings.showMinutesForNextLevelUpReview = switchView.isOn
  }

  #if !targetEnvironment(macCatalyst)
    @available(iOS 16.2, *)
    private func reviewLiveActivitySwitchChanged(_ switchView: UISwitch) {
      if switchView.isOn, !ReviewLiveActivityManager.areActivitiesEnabled {
        let message = "Live Activities are disabled for Tsurukame.\nEnable them in the Settings " +
          "app under Tsurukame ⮕ Live Activities."
        let ac = UIAlertController(title: "Live Activities disabled", message: message,
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Close", style: .cancel, handler: nil))
        present(ac, animated: true, completion: nil)
        switchView.isOn = false
        return
      }
      Settings.reviewLiveActivity = switchView.isOn
      if !switchView.isOn {
        ReviewLiveActivityManager.shared.end()
      }
    }
  #endif

  private func autoSwitchKeyboardSwitchChanged(_ switchView: UISwitch) {
    if switchView.isOn, AnswerTextField.japaneseTextInputMode == nil {
      // The user wants a Japanese keyboard but they don't have one installed.
      let device = TKMStyle.Metrics.deviceModelName
      let message = "You must add a Japanese keyboard to your \(device).\nOpen Settings then " +
        "General ⮕ Keyboard ⮕ Keyboards ⮕ Add New Keyboard."
      let ac = UIAlertController(title: "No Japanese keyboard", message: message,
                                 preferredStyle: .alert)
      ac.addAction(UIAlertAction(title: "Close", style: .cancel, handler: nil))
      present(ac, animated: true, completion: nil)
      switchView.isOn = false
      return
    }
    Settings.autoSwitchKeyboard = switchView.isOn
  }

  private func ankiModeSwitchChanged(_ switchView: UISwitch) {
    Settings.ankiMode = switchView.isOn
    Settings.ankiModeCombineReadingMeaning = false
    if let indexPath = ankiModeTaskTypeIndexPath {
      model?.setIndexPath(indexPath, hidden: !switchView.isOn)
    }
    if let indexPath = ankiModeCombineReadingMeaningIndexPath {
      model?.setIndexPath(indexPath, hidden: !switchView.isOn || Settings.ankiModeTaskType != .both)
    }
  }

  private func ankiModeCombineReadingMeaningSwitchChanged(_ switchView: UISwitch) {
    Settings.ankiModeCombineReadingMeaning = switchView.isOn
  }

  private func playAudioAutomaticallySwitchChanged(_ switchView: UISwitch) {
    Settings.playAudioAutomatically = switchView.isOn
  }

  private func interruptBackgroundAudioSwitchChanged(_ switchView: UISwitch) {
    Settings.interruptBackgroundAudio = switchView.isOn
  }

  // MARK: - Tap handlers

  private func didTapReviewBatchSize() {
    navigationController?.pushViewController(makeReviewBatchSizeViewController(), animated: true)
  }

  private func didTapIncorrectAnswerReturnDelay() {
    navigationController?.pushViewController(makeIncorrectAnswerReturnDelayViewController(),
                                             animated: true)
  }

  private func didTapReviewItemsLimit() {
    navigationController?.pushViewController(makeReviewItemsLimitViewController(), animated: true)
  }

  private func fontSizeChanged() {
    navigationController?.pushViewController(makeFontSizeViewController(), animated: true)
  }

  private func didTapLeechThreshold() {
    navigationController?.pushViewController(makeLeechThresholdViewController(), animated: true)
  }

  private func didTapReviewOrder() {
    navigationController?.pushViewController(makeReviewOrderViewController(), animated: true)
  }

  private func didTapFonts() {
    perform(segue: StoryboardSegue.ReviewSettings.fonts, sender: self)
  }

  private func didTapTaskOrder() {
    navigationController?.pushViewController(makeTaskOrderViewController(), animated: true)
  }

  private func didTapOfflineAudio() {
    perform(segue: StoryboardSegue.ReviewSettings.offlineAudio, sender: self)
  }

  private func didTapSRSLevelIndicator() {
    navigationController?.pushViewController(makeSRSLevelIndicatorViewController(), animated: true)
  }

  private func didTapAnkiModeTaskType() {
    navigationController?.pushViewController(makeAnkiModeTaskTypeViewController(), animated: true)
  }
}

func makeSRSLevelIndicatorChoiceList() -> SettingChoiceList<EnumSetting<SRSLevelIndicatorStyle>> {
  let list = SettingChoiceList(setting: Settings.$srsLevelIndicatorStyle,
                               title: "SRS Level Indicator",
                               helpText: "Shows the SRS stage of each item during reviews, either as a labelled bubble or as coloured dots.")
  list.addChoicesFromEnum()
  return list
}

func makeSRSLevelIndicatorViewController() -> UIViewController {
  SettingChoiceListViewController(choiceList: makeSRSLevelIndicatorChoiceList())
}

func makeFontSizeChoiceList() -> SettingChoiceList<Setting<Float>> {
  let list = SettingChoiceList(setting: Settings.$fontSize, title: "Font Size")
  for size in stride(from: 1.0, through: 2.5, by: 0.25) {
    let percent = Int((size * 100).rounded())
    list.addChoice(name: "\(percent)%", value: Float(size))
  }
  return list
}

func makeFontSizeViewController() -> UIViewController {
  SettingChoiceListViewController(choiceList: makeFontSizeChoiceList())
}

func makeReviewBatchSizeViewController() -> UIViewController {
  let name = "Reviews Between Meaning & Reading"
  let description =
    "The \"\(name)\" setting is ONLY used when \"back-to-back\" reviews are disabled.\n\n" +
    "When \"back-to-back\" reviews are disabled, you might be asked to review the meaning of an item and then " +

    "later after reviewing some other items, be asked to review the reading of that item. \nThe \"\(name)\" setting " +

    "controls the number of different review items you can encounter between reviewing the reading and " +

    "meaning for a given item."
  let vc = SettingChoiceListViewController(setting: Settings.$reviewBatchSize,
                                           title: name,
                                           helpText: description)
  vc.addChoicesFromRange(3 ... 10, suffix: " reviews")
  return vc
}

func incorrectAnswerReturnDelayName(_ delay: Int) -> String {
  switch delay {
  case 0: return "Immediately"
  case 1: return "After 1 item"
  default: return "After \(delay) items"
  }
}

func makeIncorrectAnswerReturnDelayViewController() -> UIViewController {
  let vc =
    SettingChoiceListViewController(setting: Settings.$incorrectAnswerReturnDelay,
                                    title: "Repeat Incorrect Answers",
                                    helpText: "When you get an item wrong, this is how many other items you'll be asked about before that item comes back.\n\n" +
                                      "Choose \"Immediately\" to be asked the same item again straight away, so you can retype the correct answer.")
  for delay in 0 ... 10 {
    vc.addChoice(name: incorrectAnswerReturnDelayName(delay), value: delay)
  }
  return vc
}

func makeReviewItemsLimitViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$reviewItemsLimit,
                                           title: "Review Batch Size",
                                           helpText: "Set the number of items to review in a session.")
  let defaultChoices = [5, 10, 15, 20, 25, 30, 50, 75, 100]
  vc.addChoicesFromRange(defaultChoices, suffix: " reviews")
  return vc
}

func makeLeechThresholdViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$leechThreshold,
                                           title: "Leech Threshold",
                                           helpText: "Leeches are the items that you regularly get wrong. The lower the leech threshold value, the more items will be considered leeches. Leeches are considered a leech if (incorrect / currentStreak^1.5 >= threshold) is true.")
  for threshold in stride(from: 1.0, through: 5.0, by: 0.25) {
    vc.addChoice(name: "\(threshold)", value: Float(threshold))
  }
  return vc
}

func makeReviewOrderViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$reviewOrder, title: "Review Order")
  vc.addChoicesFromEnum()
  return vc
}

func makeTaskOrderViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$meaningFirst,
                                           title: "Back-to-back Order")
  vc.addChoices([
    "Meaning then Reading": true,
    "Reading then Meaning": false,
  ])
  return vc
}

func makeAnkiModeTaskTypeViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$ankiModeTaskType,
                                           title: "Anki Mode Applies To")
  vc.addChoicesFromEnum()
  return vc
}
