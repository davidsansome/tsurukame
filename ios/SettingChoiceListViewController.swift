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

// Describes a list of possible choices for a single Setting, independent of the container view
// controller presenting it (either main Settings or the Review Quick Settings menu).
class SettingChoiceList<T: SettingProtocol> where T.ValueType: Equatable {
  struct Choice {
    let name: String
    let value: T.ValueType
  }

  var setting: T
  let title: String
  let helpText: String?
  private(set) var choices = [Choice]()

  // An optional function called when the user taps a choice, after the setting is saved.
  var saveFn: ((_ newValue: T.ValueType, _ viewController: UIViewController) -> Void)?

  init(setting: T, title: String, helpText: String? = nil) {
    self.setting = setting
    self.title = title
    self.helpText = helpText
  }

  // Adds a choice for each possible enum value. The Setting must be an EnumSetting.
  func addChoicesFromEnum() where T.ValueType: SettingEnum {
    for c in T.ValueType.allCases {
      addChoice(name: String(describing: c), value: c)
    }
  }

  // Adds a choice for each item in the Sequence.
  func addChoicesFromRange<S>(_ range: S, suffix: String) where S: Sequence,
    S.Element == T.ValueType {
    for value in range {
      addChoice(name: "\(value)\(suffix)", value: value)
    }
  }

  func addChoices(_ choices: KeyValuePairs<String, T.ValueType>) {
    for choice in choices {
      addChoice(name: choice.key, value: choice.value)
    }
  }

  func addChoice(name: String, value: T.ValueType) {
    choices.append(Choice(name: name, value: value))
  }

  func populate(_ model: MutableTableModel,
                sectionTitle: String? = nil,
                onSelect: @escaping (_ newValue: T.ValueType) -> Void) {
    model.add(section: sectionTitle, footer: helpText)

    let currentValue = setting.wrappedValue
    let defaultValue = setting.defaultValue
    for choice in choices {
      let isSelected = choice.value == currentValue
      let defaultText = choice.value == defaultValue ? " (default)" : ""

      model.add(BasicModelItem(style: .default, title: "\(choice.name)\(defaultText)",
                               accessoryType: isSelected ? .checkmark : .none) { [weak self] in
          guard let self else { return }
          self.setting.wrappedValue = choice.value
          onSelect(choice.value)
        })
    }
  }
}

// A view controller that shows a list of possible choices for a single Setting.
// The current value of the Setting is checked, and the default value is given a "(default)" suffix.
class SettingChoiceListViewController<T: SettingProtocol>: SettingsTableViewController,
  TKMViewController
  where T.ValueType: Equatable {
  let choiceList: SettingChoiceList<T>
  private var model: MutableTableModel!

  var canSwipeToGoBack: Bool { true }

  init(choiceList: SettingChoiceList<T>) {
    self.choiceList = choiceList

    if #available(iOS 13.0, *) {
      super.init(style: .insetGrouped)
    } else {
      super.init(style: .grouped)
    }

    title = choiceList.title
    tableView.backgroundColor = TKMStyle.Color.background
  }

  convenience init(setting: T, title: String, helpText: String? = nil) {
    self.init(choiceList: SettingChoiceList(setting: setting, title: title, helpText: helpText))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func addChoicesFromEnum() where T.ValueType: SettingEnum {
    choiceList.addChoicesFromEnum()
  }

  func addChoicesFromRange<S>(_ range: S, suffix: String) where S: Sequence,
    S.Element == T.ValueType {
    choiceList.addChoicesFromRange(range, suffix: suffix)
  }

  func addChoices(_ choices: KeyValuePairs<String, T.ValueType>) {
    choiceList.addChoices(choices)
  }

  func addChoice(name: String, value: T.ValueType) {
    choiceList.addChoice(name: name, value: value)
  }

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
    choiceList.populate(model) { [weak self] value in
      guard let self else { return }
      self.choiceList.saveFn?(value, self)
      self.navigationController?.popViewController(animated: true)
    }
    self.model = model
    styleRows(model)
    model.reloadTable()
  }
}
