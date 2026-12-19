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

private let kSectionHeaderHeight: CGFloat = 38.0
private let kSectionFooterHeight: CGFloat = 0.0

private let kFontSize: CGFloat = {
  let bodyFontDescriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
  return bodyFontDescriptor.pointSize
}()

// User-added synonyms are marked in the accent colour.
private let kMeaningSynonymColor = TKMStyle.Color.accent

private func join(_ arr: [NSAttributedString], with joinString: String) -> NSAttributedString {
  let ret = NSMutableAttributedString()
  let count = arr.count
  for i in 0 ..< count {
    ret.append(arr[i])
    if i != count - 1 {
      ret.append(attrString(joinString))
    }
  }
  return ret
}

private func renderMeanings(subject: TKMSubject,
                            studyMaterials: TKMStudyMaterials?) -> NSAttributedString {
  var strings = [NSAttributedString]()
  for meaning in subject.meanings {
    if meaning.type == .primary {
      strings.append(attrString(meaning.meaning.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
  }
  if let studyMaterials = studyMaterials {
    for meaning in studyMaterials.meaningSynonyms {
      strings.append(attrString(meaning.trimmingCharacters(in: .whitespacesAndNewlines),
                                attrs: [.foregroundColor: kMeaningSynonymColor]))
    }
  }
  for meaning in subject.meanings {
    if meaning.type != .primary, meaning.type != .blacklist,
       meaning.type != .auxiliaryWhitelist || (subject.hasRadical && Settings.showOldMnemonic) {
      let font = UIFont.systemFont(ofSize: kFontSize, weight: .light)
      strings.append(attrString(meaning.meaning.trimmingCharacters(in: .whitespacesAndNewlines),
                                attrs: [.font: font]))
    }
  }
  return join(strings, with: ", ")
}

private func renderReadings(readings: [TKMReading], primaryOnly: Bool) -> NSAttributedString {
  var strings = [NSAttributedString]()
  for reading in readings {
    if reading.isPrimary {
      var font = UIFont.systemFont(ofSize: kFontSize, weight: .regular)
      if !primaryOnly, readings.count > 1 {
        font = UIFont.systemFont(ofSize: kFontSize, weight: .bold)
      }
      strings
        .append(attrString(reading.displayText(useKatakanaForOnyomi: Settings.useKatakanaForOnyomi),
                           attrs: [.font: font as Any]))
    }
  }
  if !primaryOnly {
    for reading in readings {
      if !reading.isPrimary {
        strings
          .append(attrString(reading
              .displayText(useKatakanaForOnyomi: Settings.useKatakanaForOnyomi)))
      }
    }
  }
  return join(strings, with: ", ")
}

private func attrString(_ string: String,
                        attrs: [NSAttributedString.Key: Any]? = nil) -> NSAttributedString {
  let combinedAttrs = defaultStringAttrs().merging(attrs ?? [:]) { _, new in new }
  return NSAttributedString(string: string, attributes: combinedAttrs)
}

private func defaultStringAttrs() -> [NSAttributedString.Key: Any] {
  [.foregroundColor: TKMStyle.Color.label,
   .backgroundColor: UIColor.clear]
}

private let kMaxReadableDetailWidth: CGFloat = 740
private let kDetailHorizontalMargin: CGFloat = 16

// Separate delegate helper so SubjectDetailsView (a UITableView subclass) never forwards
// UITableViewDelegate / UIScrollViewDelegate selectors back to itself.
private final class SubjectDetailsTableDelegate: NSObject, UITableViewDelegate,
  UIPointerInteractionDelegate {
  private weak var owner: SubjectDetailsView?

  init(owner: SubjectDetailsView) {
    self.owner = owner
  }

  func tableView(_: UITableView,
                 contextMenuConfigurationForRowAt indexPath: IndexPath,
                 point _: CGPoint) -> UIContextMenuConfiguration? {
    owner?.contextMenuConfiguration(forRowAt: indexPath)
  }

  func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
    guard let owner = owner, owner.isSubjectRow(at: indexPath) else { return }
    if !cell.interactions.contains(where: { $0 is UIPointerInteraction }) {
      cell.addInteraction(UIPointerInteraction(delegate: self))
    }
  }

  func pointerInteraction(_ interaction: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    guard let owner = owner,
          let cell = interaction.view as? UITableViewCell,
          let indexPath = owner.indexPath(for: cell),
          owner.isSubjectRow(at: indexPath) else {
      return nil
    }
    return UIPointerStyle(effect: .hover(UITargetedPreview(view: cell),
                                         preferredTintMode: .overlay,
                                         prefersShadow: false,
                                         prefersScaledContent: false))
  }
}

class SubjectDetailsView: UITableView, SubjectChipDelegate {
  private var statsDateFormatter: DateFormatter!

  required init?(coder: NSCoder) {
    super.init(coder: coder)

    let scaledSectionHeaderHeight = UIFontMetrics.default.scaledValue(for: kSectionHeaderHeight)

    sectionHeaderHeight = scaledSectionHeaderHeight
    estimatedSectionHeaderHeight = scaledSectionHeaderHeight
    sectionFooterHeight = kSectionFooterHeight
    estimatedSectionFooterHeight = kSectionFooterHeight
  }

  private var services: TKMServices!
  private weak var subjectDelegate: SubjectDelegate!

  private var readingItem: ReadingModelItem?
  private var tableModel: MutableTableModel?
  private lazy var tableDelegate = SubjectDetailsTableDelegate(owner: self)
  private var lastSubjectChipTapped: SubjectChip?

  private var studyMaterials: TKMStudyMaterials!
  private var studyMaterialsChanged = false
  private var synonymSection: Int?

  // Items that are hidden, and will be shown when the Show All button is pressed.
  private var hiddenIndexPaths = [IndexPath]()

  // Button that shows all the hiddenIndexPaths.
  private var showAllButton: IndexPath?

  public func setup(services: TKMServices, delegate: SubjectDelegate) {
    self.services = services
    statsDateFormatter = services.dateProvider.dateFormatter(dateStyle: .medium, timeStyle: .short)
    subjectDelegate = delegate
    backgroundColor = TKMStyle.Color.background
    cellLayoutMarginsFollowReadableWidth = false
    insetsLayoutMarginsFromSafeArea = false
  }

  override func layoutSubviews() {
    if updateReadableMargins() {
      UIView.performWithoutAnimation {
        super.layoutSubviews()
        for subview in subviews {
          subview.layoutIfNeeded()
        }
      }
    } else {
      super.layoutSubviews()
    }
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    // Recompute horizontal margins when safe area changes since
    // insetsLayoutMarginsFromSafeArea is false.
    setNeedsLayout()
  }

  /// Computes the horizontal layout margins `(leading, trailing)` used to align cards within
  /// `width` while respecting `safeAreaInsets` and centering to `kMaxReadableDetailWidth` on wide
  /// screens.
  func readableHorizontalMargins(forWidth width: CGFloat,
                                 safeAreaInsets insets: UIEdgeInsets)
    -> (leading: CGFloat, trailing: CGFloat) {
    let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
    let safeLeading = isRTL ? insets.right : insets.left
    let safeTrailing = isRTL ? insets.left : insets.right
    let minLeading = kDetailHorizontalMargin + safeLeading
    let minTrailing = kDetailHorizontalMargin + safeTrailing
    if width > kMaxReadableDetailWidth + minLeading + minTrailing {
      let centered = floor((width - kMaxReadableDetailWidth) / 2)
      return (max(minLeading, centered), max(minTrailing, centered))
    }
    return (minLeading, minTrailing)
  }

  /// Updates horizontal layout margins using `kDetailHorizontalMargin` plus explicit
  /// `safeAreaInsets` (since `insetsLayoutMarginsFromSafeArea` is `false`), centering within
  /// `bounds.width` on wide screens and clamping each side to its safe-area minimum.
  /// Returns `true` if `directionalLayoutMargins` changed and subviews should re-layout without
  /// animation.
  private func updateReadableMargins() -> Bool {
    guard window != nil else { return false }
    let (leadingMargin, trailingMargin) = readableHorizontalMargins(forWidth: bounds.width,
                                                                    safeAreaInsets: safeAreaInsets)
    if abs(directionalLayoutMargins.leading - leadingMargin) > 0.5 ||
      abs(directionalLayoutMargins.trailing - trailingMargin) > 0.5 {
      var margins = directionalLayoutMargins
      margins.leading = leadingMargin
      margins.trailing = trailingMargin
      directionalLayoutMargins = margins
      return true
    }
    return false
  }

  public func saveStudyMaterials() {
    if !studyMaterialsChanged {
      return
    }

    if let synonymSection = synonymSection {
      // Each synonym will have an EditableTextModelItem in this section.
      var synonyms = [String]()
      let rows = tableModel!.tableView(tableModel!.tableView,
                                       numberOfRowsInSection: synonymSection)
      for row in 0 ..< rows {
        let item = tableModel?.item(inSection: synonymSection, atRow: row)
        guard let item = item as? EditableTextModelItem else { continue }

        // Don't count hidden items - they were old synonyms that were deleted.
        if tableModel!.isIndexPathHidden(IndexPath(row: row, section: synonymSection)) {
          continue
        }

        let text = item.text.string.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
          synonyms.append(text)
        }
      }
      studyMaterials.meaningSynonyms = synonyms
    }

    _ = services.localCachingClient.updateStudyMaterial(studyMaterials)
    studyMaterialsChanged = false
  }

  // Note: as there is only one option right now, this function is not called if
  // Settings.allowExcludeItems is false
  private func addOptions(_ subject: TKMSubject,
                          studyMaterials _: TKMStudyMaterials?,
                          toModel model: MutableTableModel) -> IndexPath? {
    let sectionIndexPath = model.add(section: "Options")
    let isExcluded = services.localCachingClient.isExcluded(studyMaterials: studyMaterials)

    let item = SwitchModelItem(style: .subtitle,
                               title: "Exclude this item",
                               subtitle: "Excluded items do not appear in lessons or reviews.\nYou can exclude items that you are not interesting in learning.",
                               on: isExcluded)
    // This row is often the last thing above the lesson page control, so only the switch itself
    // should exclude the item - not a stray tap anywhere on the row.
    item.togglesOnRowTap = false
    item.switchHandler = { [unowned self, unowned item] in
      let exclude = $0.isOn
      _ = services.localCachingClient.setExcluded(studyMaterials: &studyMaterials,
                                                  shouldExclude: exclude)
      if exclude {
        showExcludedUndoBanner(subject: subject, item: item)
      } else {
        dismissUndoBanner()
      }
    }
    model.add(item)

    return sectionIndexPath
  }

  // The view the undo banner is shown over: the screen this table is in, so it sits above the
  // table rather than scrolling with it.
  private var undoBannerHost: UIView { superview ?? self }

  private func showExcludedUndoBanner(subject: TKMSubject, item: SwitchModelItem) {
    UndoBanner.show(in: undoBannerHost, message: "\(subject.japanese) excluded") {
      [weak self, weak item] in
      guard let self = self else { return }
      let client = self.services.localCachingClient!
      if self.studyMaterials.subjectID == subject.id {
        _ = client.setExcluded(studyMaterials: &self.studyMaterials, shouldExclude: false)
      } else if var studyMaterials = client.getStudyMaterial(subjectId: subject.id) {
        // This view has since moved on to another subject.
        _ = client.setExcluded(studyMaterials: &studyMaterials, shouldExclude: false)
      }
      guard let item = item else { return }
      item.isOn = false
      for case let cell as SwitchModelCell in self.visibleCells where cell.$switchItem === item {
        cell.switchView.setOn(false, animated: true)
      }
    }
  }

  private func dismissUndoBanner() {
    for case let banner as UndoBanner in undoBannerHost.subviews {
      banner.dismiss(animated: true)
    }
  }

  private func addMeanings(_ subject: TKMSubject,
                           studyMaterials: TKMStudyMaterials?,
                           toModel model: MutableTableModel) -> IndexPath? {
    if subject.meanings.isEmpty {
      return nil
    }
    let text = renderMeanings(subject: subject, studyMaterials: studyMaterials)
      .string(withFontSize: kFontSize)
    let item = AttributedModelItem(text: text)

    let sectionIndexPath = model.add(section: "Meaning")
    let itemIndexPath = model.add(item)

    item.rightButtonImage = Asset.baselineEditBlack24pt.image
    item.rightButtonAccessibilityLabel = "Edit synonyms"
    item.rightButtonCallback = { [unowned self, unowned model, unowned item] cell in
      self.performBatchUpdates { [unowned self, unowned model, unowned item] in
        self.editMeaningSynonyms(item: item, itemIndexPath: itemIndexPath, cell: cell,
                                 subject: subject,
                                 studyMaterials: studyMaterials, toModel: model)
      }
    }

    return sectionIndexPath
  }

  private func editMeaningSynonyms(item: AttributedModelItem, itemIndexPath: IndexPath,
                                   cell: AttributedModelCell,
                                   subject: TKMSubject,
                                   studyMaterials: TKMStudyMaterials?,
                                   toModel model: MutableTableModel) {
    // Remove the synonyms from the text.
    item.rightButtonImage = nil
    item.text = renderMeanings(subject: subject, studyMaterials: nil)
      .string(withFontSize: kFontSize)
    cell.update()
    reloadRows(at: [itemIndexPath], with: .fade)

    // Add rows for each of the synonyms.
    if let studyMaterials = studyMaterials {
      for synonym in studyMaterials.meaningSynonyms {
        let synonymItem = EditableTextModelItem(text: NSAttributedString(string: synonym),
                                                placeholderText: "",
                                                rightButtonImage: Asset.baselineCancelBlack24pt
                                                  .image,
                                                font: UIFont.systemFont(ofSize: kFontSize))
        synonymItem.rightButtonAccessibilityLabel = "Remove synonym"
        let indexPath = model.add(synonymItem, toSection: itemIndexPath.section)
        synonymItem.rightButtonCallback = { [unowned self] _ in
          self.tableModel?.setIndexPath(indexPath, hidden: true)
        }
      }
    }

    // Add an empty row for a new synonym.
    addNewSynonymItem(model: model, itemIndexPath: itemIndexPath)

    // We're editing the synonyms. Save the section index so we can get all the edited items later.
    synonymSection = itemIndexPath.section
    studyMaterialsChanged = true
  }

  private func addNewSynonymItem(model: MutableTableModel, itemIndexPath: IndexPath) {
    let item = EditableTextModelItem(text: NSAttributedString(),
                                     placeholderText: "Add synonym...",
                                     rightButtonImage: nil,
                                     font: UIFont.systemFont(ofSize: kFontSize))
    item.becomeFirstResponderImmediately = false
    item.textChangedCallback = { [weak self] _ in
      self?.addNewSynonymItem(model: model, itemIndexPath: itemIndexPath)
      item.textChangedCallback = nil
    }
    model.add(item, toSection: itemIndexPath.section)
  }

  private func addReadings(_ subject: TKMSubject,
                           studyMaterials _: TKMStudyMaterials?,
                           toModel model: MutableTableModel) -> IndexPath {
    let primaryOnly = subject.hasKanji && !Settings.showAllReadings

    // Use the readings if there are any, otherwise, for kana-only vocabs, use the Japanese.
    var readings = subject.readings
    if readings.isEmpty {
      var reading = TKMReading()
      reading.isPrimary = true
      reading.reading = subject.japanese
      readings.append(reading)
    }

    let text = renderReadings(readings: readings,
                              primaryOnly: primaryOnly).string(withFontSize: kFontSize)
    let item = ReadingModelItem(text: text)
    if subject.hasVocabulary, !subject.vocabulary.audio.isEmpty {
      item.setAudio(services.audio, subjectID: subject.id)
    }

    readingItem = item
    let indexPath = model.add(section: "Reading")
    model.add(item)
    return indexPath
  }

  private func addComponents(_ subject: TKMSubject,
                             title: String,
                             toModel model: MutableTableModel) {
    if subject.componentSubjectIds.isEmpty {
      return
    }
    let item = SubjectCollectionModelItem(subjects: subject.componentSubjectIds,
                                          fontSize: kFontSize,
                                          localCachingClient: services.localCachingClient,
                                          delegate: self)

    model.add(section: title)
    model.add(item)
  }

  private func addSimilarKanji(_ subject: TKMSubject, toModel model: MutableTableModel) {
    let currentLevel = services.localCachingClient!.getUserInfo()!.level
    var encounteredIds = [Int64]()
    var modelItems = [SubjectModelItem]()
    for kanjiId in subject.kanji.visuallySimilarKanjiIds {
      guard let subject = services.localCachingClient.getSubject(id: kanjiId) else {
        continue
      }
      if encounteredIds.contains(subject.id) ||
        (!Settings.showSimilarKanjiAboveLevel && subject.level > currentLevel) {
        continue
      }
      encounteredIds.append(subject.id)
      modelItems.append(subjectTile(subject))
    }
    for similar in subject.kanji.visuallySimilarKanji {
      guard let subject = services.localCachingClient.getSubject(japanese: String(similar),
                                                                 type: .kanji) else {
        continue
      }
      if encounteredIds.contains(subject.id) ||
        (!Settings.showSimilarKanjiAboveLevel && subject.level > currentLevel) {
        continue
      }
      encounteredIds.append(subject.id)
      modelItems.append(subjectTile(subject))
    }
    if modelItems.count > 0 {
      model.add(section: "Visually Similar Kanji")
      for modelItem in modelItems {
        model.add(modelItem)
      }
    }
  }

  private func subjectTile(_ subject: TKMSubject) -> SubjectModelItem {
    let item = SubjectModelItem(subject: subject, delegate: subjectDelegate)
    item.showsTile = true
    return item
  }

  private func addAmalgamationSubjects(_ subject: TKMSubject, toModel model: MutableTableModel) {
    var subjects = [TKMSubject]()
    for subjectID in subject.amalgamationSubjectIds {
      if let subject = services.localCachingClient.getSubject(id: subjectID) {
        subjects.append(subject)
      }
    }

    if subjects.isEmpty {
      return
    }

    subjects.sort { a, b -> Bool in
      a.level < b.level
    }

    model.add(section: "Used in")
    for subject in subjects {
      model.add(subjectTile(subject))
    }
  }

  private func addFormattedText(_ text: String,
                                isHint: Bool,
                                toModel model: MutableTableModel)
    -> AttributedModelItem? {
    if text.isEmpty {
      return nil
    }
    let parsedText = parseFormattedText(text)

    var attributes = defaultStringAttrs()
    if isHint {
      attributes[.foregroundColor] = TKMStyle.Color.grey33
    }

    let formattedText = render(formattedText: parsedText, standardAttributes: attributes)
      .replaceFontSize(kFontSize)
    let item = AttributedModelItem(text: formattedText)
    model.add(item)
    return item
  }

  private func addContextSentences(_ subject: TKMSubject,
                                   toModel model: MutableTableModel) -> IndexPath? {
    if subject.vocabulary.sentences.isEmpty {
      return nil
    }

    let indexPath = model.add(section: "Context Sentences")
    for sentence in subject.vocabulary.sentences {
      model.add(ContextSentenceModelItem(sentence, highlightSubject: subject,
                                         defaultAttributes: defaultStringAttrs(),
                                         fontSize: kFontSize))
    }
    return indexPath
  }

  private func addPartsOfSpeech(_ vocab: TKMVocabulary, toModel model: MutableTableModel) {
    let text = vocab.commaSeparatedPartsOfSpeech
    if text.isEmpty {
      return
    }

    model.add(section: "Part of Speech")
    let item = BasicModelItem(style: .default, title: text, subtitle: nil)
    item.titleFont = UIFont.systemFont(ofSize: kFontSize)
    model.add(item)
  }

  private func addWordFrequency(_ subject: TKMSubject, toModel model: MutableTableModel) {
    guard let frequency = WordFrequency.forSubject(id: subject.id) else {
      return
    }

    model.add(section: "Frequency")
    let item = BasicModelItem(style: .value1,
                              title: frequency.isCommon ? "Common word" : "Word frequency",
                              subtitle: frequency.rankBand)
    item.titleFont = UIFont.systemFont(ofSize: kFontSize)
    item.subtitleFont = UIFont.systemFont(ofSize: kFontSize)
    model.add(item)
  }

  static var showAllFieldsCount = 0

  @objc func showAllFields() {
    if hiddenIndexPaths.isEmpty {
      return
    }

    // Deletes need to happen before insertions.
    performBatchUpdates {
      // Hide the show all button.
      if let showAllButton = showAllButton {
        tableModel?.setIndexPath(showAllButton, hidden: true)
      }

      // Show all the hidden rows.
      for indexPath in hiddenIndexPaths {
        tableModel?.setIndexPath(indexPath, hidden: false)
      }
    }

    // If the user keeps pressing the button, prompt them once to enable the showFullAnswer setting.
    if !Settings.seenFullAnswerPrompt {
      SubjectDetailsView.showAllFieldsCount += 1
      if SubjectDetailsView.showAllFieldsCount >= 10 {
        Settings.seenFullAnswerPrompt = true
        let ac = UIAlertController(title: "Always show the full answer?",
                                   message: "If you prefer, Tsurukame can always show the " +
                                     "full answer instead of hiding the part you haven't " +
                                     "answered yet.\n" +
                                     "You can change this in Settings at any time.",
                                   preferredStyle: .actionSheet)
        ac.addAction(UIAlertAction(title: "Always show", style: .default, handler: { _ in
          Settings.showFullAnswer = true
        }))
        ac.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        window?.rootViewController?.present(ac, animated: true)
      }
    }
  }

  private func addExplanation(model: MutableTableModel, title: String, text: String,
                              hint: String? = nil, note: String? = nil,
                              noteChangedCallback: ((_ text: String) -> Void)? = nil)
    -> IndexPath? {
    if text.isEmpty {
      return nil
    }
    let hasNote = !(note ?? "").isEmpty
    let indexPath = model.add(section: title)
    let explanationItem = addFormattedText(text, isHint: false,
                                           toModel: model)
    // Add the hint if present.
    if let hint = hint {
      _ = addFormattedText(hint, isHint: true, toModel: model)
    }

    if hasNote, let note = note {
      // If there is a note, add it with its own edit button.
      // Convert web-style <mark> tags to API-style tags first
      let convertedNote = convertWebMarkTagsToAPITags(note)
      let parsedNote = parseFormattedText(convertedNote)
      let formattedNote = render(formattedText: parsedNote,
                                 standardAttributes: defaultStringAttrs())
        .replaceFontSize(kFontSize)

      let noteItem = EditableTextModelItem(text: formattedNote,
                                           placeholderText: "Add a note",
                                           rightButtonImage: Asset.baselineEditBlack24pt.image,
                                           font: UIFont.systemFont(ofSize: kFontSize))
      noteItem.rightButtonAccessibilityLabel = "Edit note"

      // When editing starts, show the original HTML
      noteItem.rightButtonCallback = { [weak noteItem] cell in
        if let editableCell = cell as? EditableTextModelCell {
          // Update the model so the cell stays in edit mode if it's reused after scrolling.
          noteItem?.rightButtonImage = nil
          noteItem?.text = NSAttributedString(string: note)
          // Show original HTML when editing
          editableCell.textView.text = note
          // Remove the right button
          cell.removeRightButton()
          // Make it editable
          editableCell.textView.isEditable = true
          editableCell.textView.becomeFirstResponder()
        }
      }

      noteItem.textChangedCallback = noteChangedCallback
      model.add(noteItem)
    } else if noteChangedCallback != nil {
      // If there is no note, add a hidden empty note item that will be set visible by the edit
      // button on the explanation.
      let noteItem = EditableTextModelItem(text: NSAttributedString(),
                                           placeholderText: "Add a note",
                                           rightButtonImage: nil,
                                           font: UIFont.systemFont(ofSize: kFontSize))
      let noteIndex = model.add(noteItem, hidden: true)

      explanationItem?.rightButtonImage = Asset.baselineNoteAddBlack24pt.image
      explanationItem?.rightButtonAccessibilityLabel = "Add note"
      explanationItem?.rightButtonCallback = { [unowned self] (cell: AttributedModelCell) in
        cell.removeRightButton()
        // Show the note item.
        self.tableModel?.setIndexPath(noteIndex, hidden: false)
      }
      noteItem.textChangedCallback = noteChangedCallback
    }
    return indexPath
  }

  private func addShowAllButton(hiddenIndexPaths: [IndexPath?],
                                model: MutableTableModel) {
    self.hiddenIndexPaths = hiddenIndexPaths.filter {
      $0 != nil
    } as! [IndexPath]

    if self.hiddenIndexPaths.isEmpty {
      return
    }

    for indexPath in self.hiddenIndexPaths {
      model.setIndexPath(indexPath, hidden: true)
    }

    showAllButton = model.addSection()
    model.add(PillModelItem(text: "Show all information",
                            fontSize: kFontSize) { [weak self] in
        self?.showAllFields()
      })
  }

  private func addArtwork(_ subject: TKMSubject, _ model: MutableTableModel) {
    // Add the Artwork section.
    if #available(iOS 15.0, *), Settings.showArtwork,
       services.reachability.isReachable(),
       ArtworkManager.contains(subjectID: subject.id) {
      model.add(section: "Artwork by @AmandaBear")
      model.add(ArtworkModelItem(subjectID: subject.id))
    }
  }

  private func addRadicalMnemonicSvg(_ subject: TKMSubject, _ model: MutableTableModel) {
    // Add the Radical Mnemonic section.
    if Settings.showRadicalMnemonic,
       services.reachability.isReachable() ||
       RadicalMnemonicImageCache.hasCachedImageForSubjectId(subject.id),
       ArtworkManager.containsRadical(subjectID: subject.id) {
      model.add(section: "Radical mnemonic artwork by WaniKani")
      model.add(RadicalMnemonicModelItem(subjectId: subject.id))
    }
  }

  public func update(withSubject subject: TKMSubject, studyMaterials: TKMStudyMaterials?,
                     assignment: TKMAssignment?, task: ReviewItem?,
                     alwaysShowLevel: Bool = false) {
    if FeatureFlags.dumpSubjectTextproto {
      print(subject)
    }

    let model = MutableTableModel(tableView: self, delegate: tableDelegate), isReview = task != nil
    model.useSectionHeaderHeightFromView = true

    readingItem = nil
    studyMaterialsChanged = false
    if studyMaterials != nil {
      self.studyMaterials = studyMaterials
    } else {
      self.studyMaterials = TKMStudyMaterials()
      self.studyMaterials.subjectID = subject.id
    }

    let setMeaningNote = { [unowned self] (_ text: String) in
      if self.studyMaterials != nil {
        self.studyMaterials!.meaningNote = services.localCachingClient
          .makeMeaningNote(studyMaterials: self.studyMaterials!,
                           note: text)
      }
      self.studyMaterialsChanged = true
    }
    let setReadingNote = { [weak self] (_ text: String) in
      self?.studyMaterials.readingNote = text
      self?.studyMaterialsChanged = true
    }

    let meaningAttempted = task?.answeredMeaning == true || task?.answer.meaningWrong == true
    let readingAttempted = task?.answeredReading == true || task?.answer.readingWrong == true
    let meaningShown = !isReview || meaningAttempted
    let readingShown = !isReview || readingAttempted
    let optionsShown = !isReview && subject.subjectType == .vocabulary && Settings
      .allowExcludeItems

    var meaningNote = ""
    if studyMaterials != nil {
      meaningNote = services.localCachingClient
        .getMeaningNoteDisplay(studyMaterials: studyMaterials!)
    }

    if subject.hasRadical {
      let meanings = addMeanings(subject, studyMaterials: studyMaterials, toModel: model)

      let mnemonic = addExplanation(model: model, title: "Mnemonic", text: subject.radical.mnemonic,
                                    note: meaningNote,
                                    noteChangedCallback: setMeaningNote)

      var oldMnemonic: IndexPath?
      if Settings.showOldMnemonic, !subject.radical.deprecatedMnemonic.isEmpty {
        oldMnemonic = addExplanation(model: model, title: "Old Mnemonic",
                                     text: subject.radical.deprecatedMnemonic)
      }

      if !meaningShown {
        addShowAllButton(hiddenIndexPaths: [meanings, mnemonic, oldMnemonic], model: model)
      }
      addRadicalMnemonicSvg(subject, model)
      addArtwork(subject, model)
      addAmalgamationSubjects(subject, toModel: model)
    }

    if subject.hasKanji {
      let meanings = addMeanings(subject, studyMaterials: studyMaterials, toModel: model)
      let readings = addReadings(subject, studyMaterials: studyMaterials, toModel: model)

      addComponents(subject, title: "Radicals", toModel: model)

      let meaningExplanation = addExplanation(model: model, title: "Meaning Explanation",
                                              text: subject.kanji.meaningMnemonic,
                                              hint: subject.kanji.meaningHint,
                                              note: meaningNote,
                                              noteChangedCallback: setMeaningNote)
      let readingExplanation = addExplanation(model: model, title: "Reading Explanation",
                                              text: subject.kanji.readingMnemonic,
                                              hint: subject.kanji.readingHint,
                                              note: studyMaterials?.readingNote,
                                              noteChangedCallback: setReadingNote)

      if !meaningShown, !readingShown {
        addShowAllButton(hiddenIndexPaths: [meanings, readings, meaningExplanation,
                                            readingExplanation],
                         model: model)
      } else if !meaningShown {
        // Reading explanations often contain the meaning, so hide it as well.
        addShowAllButton(hiddenIndexPaths: [meanings, meaningExplanation, readingExplanation],
                         model: model)
      } else if !readingShown {
        addShowAllButton(hiddenIndexPaths: [readings, readingExplanation], model: model)
      }

      addArtwork(subject, model)
      addSimilarKanji(subject, toModel: model)
      addAmalgamationSubjects(subject, toModel: model)
    }

    if subject.hasVocabulary {
      let meanings = addMeanings(subject, studyMaterials: studyMaterials, toModel: model)
      let readings = addReadings(subject, studyMaterials: studyMaterials, toModel: model)

      addComponents(subject, title: "Kanji", toModel: model)

      let meaningExplanation = addExplanation(model: model, title: "Meaning Explanation",
                                              text: subject.vocabulary.meaningExplanation,
                                              note: meaningNote,
                                              noteChangedCallback: setMeaningNote)
      let readingExplanation = addExplanation(model: model, title: "Reading Explanation",
                                              text: subject.vocabulary.readingExplanation,
                                              note: studyMaterials?.readingNote,
                                              noteChangedCallback: setReadingNote)

      if !meaningShown, !readingShown {
        addShowAllButton(hiddenIndexPaths: [meanings, readings, meaningExplanation,
                                            readingExplanation],
                         model: model)
      } else if !meaningShown {
        // Reading explanations often contain the meaning, so hide it as well.
        addShowAllButton(hiddenIndexPaths: [meanings, meaningExplanation, readingExplanation],
                         model: model)
      } else if !readingShown {
        addShowAllButton(hiddenIndexPaths: [readings, readingExplanation], model: model)
      }

      // Add context sentences after the Show All button, since they're quite big.
      let contextSentences = addContextSentences(subject, toModel: model)
      if !meaningShown, let contextSentences = contextSentences {
        model.setIndexPath(contextSentences, hidden: true)
        hiddenIndexPaths.append(contextSentences)
      }

      addPartsOfSpeech(subject.vocabulary, toModel: model)
      addWordFrequency(subject, toModel: model)
    }

    // Your progress, SRS level, next review, first started, reached guru
    let statsShown = assignment != nil && Settings.showStatsSection
    if statsShown || alwaysShowLevel {
      model.add(section: "Stats")
      model.add(BasicModelItem(style: .value1, title: "WaniKani Level",
                               subtitle: String(subject.level)))
    }

    if let subjectAssignment = assignment, statsShown {
      if subjectAssignment.hasStartedAt {
        if subjectAssignment.hasSrsStageNumber {
          model.add(BasicModelItem(style: .value1, title: "SRS Stage",
                                   subtitle: subjectAssignment.srsStage.description))
        }
        model.add(BasicModelItem(style: .value1, title: "Started",
                                 subtitle: statsDateFormatter
                                   .string(from: subjectAssignment.startedAtDate)))
        if subjectAssignment.hasAvailableAt {
          model.add(BasicModelItem(style: .value1, title: "Next Review",
                                   subtitle: statsDateFormatter
                                     .string(from: subjectAssignment.availableAtDate)))
        }
        if subjectAssignment.hasPassedAt {
          model.add(BasicModelItem(style: .value1, title: "Passed",
                                   subtitle: statsDateFormatter
                                     .string(from: subjectAssignment.passedAtDate)))
        }
        if subjectAssignment.hasBurnedAt {
          model.add(BasicModelItem(style: .value1, title: "Burned",
                                   subtitle: statsDateFormatter
                                     .string(from: subjectAssignment.burnedAtDate)))
        }
      }

      // TODO: When possible in the API, add a resurrect button.
    }

    if optionsShown {
      _ = addOptions(subject, studyMaterials: studyMaterials, toModel: model)
    }

    if FeatureFlags.showSubjectDeveloperOptions {
      model.add(section: "Developer options")
      model.add(BasicModelItem(style: .default, title: "Open practice review") { [unowned self] in
        self.subjectDelegate.openPracticeReview(subject)
      })
    }

    tableModel = model
    model.reloadTable()
  }

  @objc public func deselectLastSubjectChipTapped() {
    lastSubjectChipTapped?.backgroundColor = nil
  }

  @objc public func playAudio() {
    readingItem?.playAudio()
  }

  override func didMoveToSuperview() {
    // Break the reference cycle between the table model and the table view (self) when the view
    // is removed from the hierarcy.
    if superview == nil {
      tableModel = nil
    }
  }

  // MARK: - Context menu & pointer helpers

  fileprivate func isSubjectRow(at indexPath: IndexPath) -> Bool {
    guard let model = tableModel else { return false }
    let modelPath = model.viewIndexPathToModelIndexPath(indexPath)
    return model.item(inSection: modelPath.section, atRow: modelPath.row) is SubjectModelItem
  }

  fileprivate func contextMenuConfiguration(forRowAt indexPath: IndexPath)
    -> UIContextMenuConfiguration? {
    guard let model = tableModel else { return nil }
    let modelPath = model.viewIndexPathToModelIndexPath(indexPath)
    guard let item = model.item(inSection: modelPath.section, atRow: modelPath.row)
      as? SubjectModelItem else {
      return nil
    }
    return SubjectCatalogueHelpers.contextMenuConfiguration(for: item.subject) { [weak self] in
      self?.subjectDelegate?.didTapSubject(item.subject)
    }
  }

  // MARK: - SubjectChipDelegate

  func didTapSubjectChip(_ chip: SubjectChip) {
    lastSubjectChipTapped = chip

    chip.backgroundColor = TKMStyle.Color.grey80
    if let subject = chip.subject {
      subjectDelegate.didTapSubject(subject)
    }
  }

  /// Converts web-style <mark> tags to API-style tags
  /// <mark title="Reading" class="reading-highlight">text</mark> → <reading>text</reading>
  /// <mark title="Kanji" class="kanji-highlight">text</mark> → <kanji>text</kanji>
  /// <mark title="Radical" class="radical-highlight">text</mark> → <radical>text</radical>
  /// <mark title="Vocabulary" class="vocabulary-highlight">text</mark> →
  /// <vocabulary>text</vocabulary>
  private func convertWebMarkTagsToAPITags(_ text: String) -> String {
    var result = text

    // Pattern to match <mark title="..." class="...">text</mark>
    let pattern = #"<mark\s+title="([^"]+)"[^>]*>([^<]+)</mark>"#

    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
      return result
    }

    let range = NSRange(result.startIndex..., in: result)
    let matches = regex.matches(in: result, options: [], range: range)

    // Process in reverse order to not affect indices
    for match in matches.reversed() {
      guard let titleRange = Range(match.range(at: 1), in: result),
            let contentRange = Range(match.range(at: 2), in: result),
            let fullRange = Range(match.range, in: result) else {
        continue
      }

      let title = String(result[titleRange])
      let content = String(result[contentRange])

      // Map title to tag name
      let tagName: String
      switch title.lowercased() {
      case "reading":
        tagName = "reading"
      case "kanji":
        tagName = "kanji"
      case "radical":
        tagName = "radical"
      case "vocabulary":
        tagName = "vocabulary"
      default:
        tagName = "b" // fallback to bold for unknown types
      }

      let replacement = "<\(tagName)>\(content)</\(tagName)>"
      result.replaceSubrange(fullRange, with: replacement)
    }

    return result
  }
}
