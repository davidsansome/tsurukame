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

class ReviewQuickSettingsDisplayMenu: ReviewQuickSettingsTable {
  override func rerender() {
    let model = MutableTableModel(tableView: tableView, delegate: self)

    model.add(section: "Display")
    model.add(BasicModelItem(style: .value1, title: "Dark/light mode",
                             subtitle: Settings.interfaceStyle.description,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in
        self.navigationController?
          .pushViewController(ReviewQuickSettingsChoiceMenu(choiceList: makeInterfaceStyleChoiceList(),
                                                            services: self.services,
                                                            delegate: self.delegate),
                              animated: true)
      })
    model.add(CheckmarkModelItem(style: .default, title: "Wave pattern background",
                                 on: Settings.showWavesBackground) { [weak self] on in
        Settings.showWavesBackground = on
        self?.delegate?.quickSettingsChanged()
      })
    model.add(BasicModelItem(style: .value1, title: "SRS level indicator",
                             subtitle: Settings.srsLevelIndicatorStyle.description,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in
        self.navigationController?
          .pushViewController(ReviewQuickSettingsChoiceMenu(choiceList: makeSRSLevelIndicatorChoiceList(),
                                                            services: self.services,
                                                            delegate: self.delegate),
                              animated: true)
      })
    model.add(CheckmarkModelItem(style: .default, title: "WaniKani level indicator",
                                 on: Settings.showWaniKaniLevelIndicator) { [weak self] on in
        Settings.showWaniKaniLevelIndicator = on
        self?.delegate?.quickSettingsChanged()
      })
    model.add(BasicModelItem(style: .default, title: "Fonts",
                             subtitle: nil, accessoryType: .disclosureIndicator) {
        [unowned self] in
        self.navigationController?
          .pushViewController(ReviewQuickSettingsFontsMenu(services: self.services,
                                                           delegate: self.delegate),
                              animated: true)
      })
    let fontSizeText = Settings.fontSize != 0.0
      ? "\(Int((Settings.fontSize * 100).rounded()))%"
      : nil
    model.add(BasicModelItem(style: .value1, title: "Font size",
                             subtitle: fontSizeText,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in
        self.navigationController?
          .pushViewController(ReviewQuickSettingsChoiceMenu(choiceList: makeFontSizeChoiceList(),
                                                            services: self.services,
                                                            delegate: self.delegate),
                              animated: true)
      })

    self.model = model
    model.reloadTable()
  }
}
