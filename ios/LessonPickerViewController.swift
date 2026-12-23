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
import WaniKaniAPI

private let kColumns = 4
private let kMaxReadableWidth: CGFloat = 740
private let kTileHeight: CGFloat = 84
private let kTileSpacing: CGFloat = 8
private let kTileHorizontalPadding: CGFloat = 6
private let kTileCornerRadius: CGFloat = 16
private let kJapaneseFontSize: CGFloat = 26
private let kJapaneseFont = UIFont(name: TKMStyle.japaneseFontName, size: kJapaneseFontSize) ??
  UIFont.systemFont(ofSize: kJapaneseFontSize)
private let kSectionHeaderKind = UICollectionView.elementKindSectionHeader

// Lessons available to pick, as a grid of coloured tiles grouped by level and subject type. Tapping
// tiles selects them, and the bar along the bottom starts lessons for the selection.
class LessonPickerViewController: UIViewController, UICollectionViewDataSource,
  UICollectionViewDelegate {
  var services: TKMServices!

  private struct Group {
    let title: String
    let items: [(subject: TKMSubject, reviewItem: ReviewItem)]
  }

  private var groups = [Group]()
  private var selectedItems: [Int64: ReviewItem] = [:]
  private var isFilterEnabled = false
  private var hiddenVocabCount = 0

  private var collectionView: UICollectionView!
  private let filterBanner = LessonPickerFilterBanner()
  private let bottomBar = LessonPickerBottomBar()

  func setup(services: TKMServices) {
    self.services = services
  }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.title = "Lesson picker"
    navigationItem.largeTitleDisplayMode = .always
    setupOverflowMenu()

    view.backgroundColor = TKMStyle.Color.background
    loadGroups()

    collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
    collectionView.backgroundColor = TKMStyle.Color.background
    collectionView.dataSource = self
    collectionView.delegate = self
    collectionView.allowsMultipleSelection = true
    collectionView.register(LessonPickerTileCell.self, forCellWithReuseIdentifier: "tile")
    collectionView.register(LessonPickerHeaderView.self,
                            forSupplementaryViewOfKind: kSectionHeaderKind,
                            withReuseIdentifier: "header")
    collectionView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(collectionView)

    filterBanner.isHidden = true
    filterBanner.onShowAll = { [weak self] in
      self?.setFilterEnabled(false)
    }
    filterBanner.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(filterBanner)

    bottomBar.startButton.addAction(UIAction { [unowned self] _ in
      self.perform(segue: StoryboardSegue.LessonPicker.startCustomLessons, sender: self)
    }, for: .touchUpInside)
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(bottomBar)

    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: view.topAnchor),
      collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      filterBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      filterBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      filterBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    updateSelection()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let oldTopInset = collectionView.contentInset.top
    let topInset: CGFloat = isFilterEnabled ? filterBanner.frame.height : 0
    if oldTopInset != topInset {
      let wasAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
      collectionView.contentInset.top = topInset
      collectionView.verticalScrollIndicatorInsets.top = topInset
      if wasAtTop {
        collectionView.contentOffset.y -= (topInset - oldTopInset)
      }
    }

    // Keep the last row clear of the bottom bar.
    let bottomInset = bottomBar.frame.height - view.safeAreaInsets.bottom
    if collectionView.contentInset.bottom != bottomInset {
      collectionView.contentInset.bottom = bottomInset
      collectionView.verticalScrollIndicatorInsets.bottom = bottomInset
    }
  }

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.LessonPicker(segue) {
    case .startCustomLessons:
      let vc = segue.destination as! LessonsViewController
      vc.setup(services: services, items: Array(selectedItems.values))
    default:
      break
    }
  }

  // MARK: - Filter Menu

  private func setupOverflowMenu() {
    let menuButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"),
                                     menu: makeFilterMenu())
    menuButton.accessibilityLabel = "Lesson picker options"
    menuButton.accessibilityIdentifier = "lessonPickerOptionsButton"
    navigationItem.rightBarButtonItem = menuButton
  }

  private func makeFilterMenu() -> UIMenu {
    let toggleAction = UIAction(title: "Hide alternate readings",
                                subtitle: "Only show vocab using each kanji's primary reading",
                                image: UIImage(systemName: "line.3.horizontal.decrease"),
                                state: isFilterEnabled ? .on : .off) { [weak self] _ in
      guard let self = self else { return }
      self.setFilterEnabled(!self.isFilterEnabled)
    }
    return UIMenu(children: [toggleAction])
  }

  private func setFilterEnabled(_ enabled: Bool) {
    guard isFilterEnabled != enabled else { return }
    isFilterEnabled = enabled

    navigationItem.rightBarButtonItem?.menu = makeFilterMenu()
    navigationItem.rightBarButtonItem?.image =
      UIImage(systemName: enabled ? "ellipsis.circle.fill" : "ellipsis.circle")

    groups.removeAll()
    loadGroups()

    let visibleIds = Set(groups.flatMap { $0.items.map(\.reviewItem.assignment.subjectID) })
    selectedItems = selectedItems.filter { visibleIds.contains($0.key) }

    collectionView.reloadData()
    for (section, group) in groups.enumerated() {
      for (row, item) in group.items.enumerated()
        where selectedItems[item.reviewItem.assignment.subjectID] != nil {
        collectionView.selectItem(at: IndexPath(item: row, section: section),
                                  animated: false,
                                  scrollPosition: [])
      }
    }

    filterBanner.hiddenCount = hiddenVocabCount
    filterBanner.isHidden = !enabled
    view.setNeedsLayout()
    view.layoutIfNeeded()
    updateSelection()
  }

  // MARK: - Data

  private func loadGroups() {
    let assignments = services.localCachingClient.getNonExcludedAssignments()
    var reviewItems = ReviewItem.readyForLessons(assignments: assignments,
                                                 localCachingClient: services.localCachingClient)
    hiddenVocabCount = 0

    if isFilterEnabled {
      let learnedKanjiSubjects = services.localCachingClient.getLearnedKanjiSubjects()
      let filtered = filterVocabularyWithKnownReadings(reviewItems: reviewItems,
                                                       learnedKanjis: learnedKanjiSubjects)
      reviewItems = filtered.items
      hiddenVocabCount = filtered.hiddenCount
    }

    var byLevelAndType = [Int32: [TKMSubject.TypeEnum: [(TKMSubject, ReviewItem)]]]()
    for reviewItem in reviewItems {
      let assignment = reviewItem.assignment
      guard let subject = reviewItem.subject ?? services.localCachingClient
        .getSubject(id: assignment.subjectID) else {
        continue
      }
      byLevelAndType[assignment.level, default: [:]][subject.subjectType, default: []]
        .append((subject, reviewItem))
    }

    let types: [(TKMSubject.TypeEnum, String)] =
      [(.radical, "Radicals"), (.kanji, "Kanji"), (.vocabulary, "Vocabulary")]
    for (level, byType) in byLevelAndType.sorted(by: { $0.key < $1.key }) {
      for (type, name) in types {
        if let items = byType[type], !items.isEmpty {
          groups.append(Group(title: "Level \(level) · \(name) (\(items.count))",
                              items: items.map { (subject: $0.0, reviewItem: $0.1) }))
        }
      }
    }
  }

  private typealias FilterResult = (items: [ReviewItem], hiddenCount: Int)

  /// Keeps radicals, kanji and kana-only vocabulary untouched. Vocabulary with kanji is kept only
  /// when all its kanji are learned (SRS Guru+) and one of its primary readings can be built by
  /// reading each kanji with one of its learned primary readings, allowing okurigana, rendaku, and
  /// gemination.
  private func filterVocabularyWithKnownReadings(reviewItems: [ReviewItem],
                                                 learnedKanjis: [TKMSubject]) -> FilterResult {
    var vocabulary: [ReviewItem] = []
    var radicalsAndKanjis: [ReviewItem] = []
    // Primary readings of each learned kanji, keyed by the kanji character.
    var kanjiReadings: [String: [String]] = [:]

    for subject in learnedKanjis {
      let primaryReadings = subject.readings.filter(\TKMReading.isPrimary).map(\TKMReading.reading)
      if !primaryReadings.isEmpty {
        kanjiReadings[subject.slug] = primaryReadings
      }
    }

    for reviewItem in reviewItems {
      if reviewItem.assignment.subjectType == .vocabulary {
        vocabulary.append(reviewItem)
      } else {
        radicalsAndKanjis.append(reviewItem)
      }
    }

    var filteredVocabulary: [ReviewItem] = []
    var hiddenCount = 0
    for vocab in vocabulary {
      let assignment = vocab.assignment
      guard let vocabularySubject = vocab.subject ?? services.localCachingClient
        .getSubject(id: assignment.subjectID) else {
        continue
      }

      // Kana-only vocabulary has no component kanji, so there is nothing to filter: keep it.
      if vocabularySubject.componentSubjectIds.isEmpty {
        filteredVocabulary.append(vocab)
        continue
      }

      let vocabularyReadings = vocabularySubject.readings
        .filter(\TKMReading.isPrimary)
        .map(\TKMReading.reading)

      if VocabularyReadingFilter.matches(word: vocabularySubject.slug,
                                         readings: vocabularyReadings,
                                         kanjiReadings: kanjiReadings) {
        filteredVocabulary.append(vocab)
      } else {
        hiddenCount += 1
      }
    }

    return (radicalsAndKanjis + filteredVocabulary, hiddenCount)
  }

  private func updateSelection() {
    bottomBar.count = selectedItems.count
  }

  // MARK: - Layout

  private func makeLayout() -> UICollectionViewLayout {
    UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
      let availableWidth = environment.container.effectiveContentSize.width
      let horizontalInset = max(16, floor((availableWidth - kMaxReadableWidth) / 2))
      let contentWidth = max(0, availableWidth - horizontalInset * 2)
      let columns = availableWidth >= 600
        ? max(kColumns, min(6, Int(floor(contentWidth / 110))))
        : kColumns

      let columnWidth = max(0, (contentWidth - CGFloat(columns - 1) * kTileSpacing) /
        CGFloat(columns))
      let singleTileInnerWidth = max(0, columnWidth - kTileHorizontalPadding * 2)
      let items = self.flatMap {
        sectionIndex < $0.groups.count ? $0.groups[sectionIndex].items : nil
      } ?? []
      let spans = items.map { item -> Int in
        let width = Self.japaneseDisplayWidth(for: item.subject)
        return LessonPickerGridLayout.columnSpan(textWidth: width,
                                                 singleTileInnerWidth: singleTileInnerWidth,
                                                 columns: columns)
      }
      let layoutResult = LessonPickerGridLayout.pack(spans: spans, columns: columns)
      let groupHeight = max(1, LessonPickerGridLayout.totalHeight(rowCount: layoutResult.rowCount,
                                                                  tileHeight: kTileHeight,
                                                                  spacing: kTileSpacing))

      let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                             heightDimension: .absolute(groupHeight))
      let group = NSCollectionLayoutGroup.custom(layoutSize: groupSize) { _ in
        layoutResult.placements.map { placement in
          NSCollectionLayoutGroupCustomItem(frame: LessonPickerGridLayout.frame(for: placement,
                                                                                columnWidth: columnWidth,
                                                                                tileHeight: kTileHeight,
                                                                                spacing: kTileSpacing))
        }
      }
      let section = NSCollectionLayoutSection(group: group)
      section.contentInsets = .init(top: 4, leading: horizontalInset,
                                    bottom: 14,
                                    trailing: horizontalInset)
      let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                              heightDimension: .estimated(30))
      let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize,
                                                               elementKind: kSectionHeaderKind,
                                                               alignment: .top)
      section.boundarySupplementaryItems = [header]
      return section
    }
  }

  private static func japaneseDisplayWidth(for subject: TKMSubject) -> CGFloat {
    if subject.hasRadical, subject.radical.hasCharacterImageFile_p {
      return kJapaneseFontSize
    }
    if subject.japanese.isEmpty {
      return 0
    }
    return ceil((subject.japanese as NSString).size(withAttributes: [.font: kJapaneseFont]).width)
  }

  // MARK: - UICollectionViewDataSource

  func numberOfSections(in _: UICollectionView) -> Int {
    groups.count
  }

  func collectionView(_: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    groups[section].items.count
  }

  func collectionView(_ collectionView: UICollectionView,
                      cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath)
      as! LessonPickerTileCell
    cell.subject = groups[indexPath.section].items[indexPath.item].subject
    return cell
  }

  func collectionView(_ collectionView: UICollectionView,
                      viewForSupplementaryElementOfKind kind: String,
                      at indexPath: IndexPath) -> UICollectionReusableView {
    let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind,
                                                                 withReuseIdentifier: "header",
                                                                 for: indexPath)
      as! LessonPickerHeaderView
    header.title = groups[indexPath.section].title
    return header
  }

  // MARK: - UICollectionViewDelegate

  func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    let item = groups[indexPath.section].items[indexPath.item]
    selectedItems[item.subject.id] = item.reviewItem
    updateSelection()
  }

  func collectionView(_: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
    selectedItems.removeValue(forKey: groups[indexPath.section].items[indexPath.item].subject.id)
    updateSelection()
  }

  func collectionView(_: UICollectionView,
                      contextMenuConfigurationForItemAt indexPath: IndexPath,
                      point _: CGPoint) -> UIContextMenuConfiguration? {
    guard indexPath.section < groups.count,
          indexPath.item < groups[indexPath.section].items.count else {
      return nil
    }
    let subject = groups[indexPath.section].items[indexPath.item].subject
    return SubjectCatalogueHelpers
      .contextMenuConfiguration(for: subject,
                                identifier: indexPath as NSIndexPath) { [weak self] in
        self?.openSubjectDetails(subject)
      }
  }

  func collectionView(_ collectionView: UICollectionView,
                      previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration)
    -> UITargetedPreview? {
    guard let indexPath = configuration.identifier as? IndexPath else {
      return nil
    }
    return targetedPreview(in: collectionView, at: indexPath)
  }

  func collectionView(_ collectionView: UICollectionView,
                      previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration)
    -> UITargetedPreview? {
    guard let indexPath = configuration.identifier as? IndexPath else {
      return nil
    }
    return targetedPreview(in: collectionView, at: indexPath)
  }

  private func targetedPreview(in collectionView: UICollectionView,
                               at indexPath: IndexPath) -> UITargetedPreview? {
    guard let cell = collectionView.cellForItem(at: indexPath) else {
      return nil
    }
    let parameters = UIPreviewParameters()
    parameters.backgroundColor = .clear
    parameters.visiblePath = UIBezierPath(roundedRect: cell.contentView.bounds,
                                          cornerRadius: kTileCornerRadius)
    return UITargetedPreview(view: cell.contentView, parameters: parameters)
  }

  private func openSubjectDetails(_ subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject)
    navigationController?.pushViewController(vc, animated: true)
  }
}

// A subject in its type's colour, with its primary meaning underneath. When selected it gets an
// ink ring and a check badge.
private class LessonPickerTileCell: UICollectionViewCell, UIPointerInteractionDelegate {
  private let japaneseLabel = UILabel()
  private let meaningLabel = UILabel()
  private let ring = UIView()
  private let badge = UIImageView()

  var subject: TKMSubject! {
    didSet {
      contentView.backgroundColor = TKMStyle.color2(forSubjectType: subject.subjectType)
      japaneseLabel.attributedText = japaneseText(subject, imageSize: 26)
      meaningLabel.text = subject.primaryMeaning
      accessibilityLabel = "\(subject.japanese), \(subject.primaryMeaning)"
    }
  }

  override var isSelected: Bool {
    didSet { updateSelection() }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isAccessibilityElement = true
    contentView.layer.cornerRadius = kTileCornerRadius
    contentView.layer.cornerCurve = .continuous

    // The ring sits outside the tile with a gap of paper between them.
    ring.layer.cornerRadius = kTileCornerRadius + 5
    ring.layer.cornerCurve = .continuous
    ring.layer.borderWidth = 2
    ring.isUserInteractionEnabled = false
    ring.translatesAutoresizingMaskIntoConstraints = false
    insertSubview(ring, at: 0)

    japaneseLabel.font = kJapaneseFont
    japaneseLabel.textColor = .white
    japaneseLabel.textAlignment = .center
    japaneseLabel.adjustsFontSizeToFitWidth = true
    japaneseLabel.minimumScaleFactor = 0.5
    japaneseLabel.baselineAdjustment = .alignCenters
    japaneseLabel.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(japaneseLabel)

    meaningLabel.font = UIFont.systemFont(ofSize: 11, weight: .medium)
    meaningLabel.textColor = .white
    meaningLabel.textAlignment = .center
    meaningLabel.numberOfLines = 2
    meaningLabel.lineBreakMode = .byTruncatingTail
    meaningLabel.allowsDefaultTighteningForTruncation = true
    meaningLabel.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(meaningLabel)
    // Always make the label two lines tall, so that it vertically centers a one-line meaning in the
    // space. Measured, because on Mac two lines are taller than twice the font's lineHeight.
    meaningLabel.text = "A\nA"
    let twoLineHeight = ceil(meaningLabel.intrinsicContentSize.height)
    meaningLabel.text = nil

    badge.image = UIImage(systemName: "checkmark",
                          withConfiguration: UIImage.SymbolConfiguration(pointSize: 10,
                                                                         weight: .heavy))
    badge.contentMode = .center
    badge.layer.cornerRadius = 11
    badge.layer.borderWidth = 2
    badge.clipsToBounds = true
    badge.translatesAutoresizingMaskIntoConstraints = false
    addSubview(badge)

    NSLayoutConstraint.activate([
      ring.topAnchor.constraint(equalTo: topAnchor, constant: -5),
      ring.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -5),
      ring.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 5),
      ring.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 5),
      japaneseLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
      japaneseLabel.heightAnchor.constraint(equalToConstant: 30),
      japaneseLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor,
                                             constant: kTileHorizontalPadding),
      japaneseLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor,
                                              constant: -kTileHorizontalPadding),
      meaningLabel.topAnchor.constraint(equalTo: japaneseLabel.bottomAnchor, constant: 4),
      meaningLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor,
                                            constant: kTileHorizontalPadding),
      meaningLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor,
                                             constant: -kTileHorizontalPadding),
      meaningLabel.heightAnchor.constraint(equalToConstant: twoLineHeight),
      badge.widthAnchor.constraint(equalToConstant: 22),
      badge.heightAnchor.constraint(equalToConstant: 22),
      badge.topAnchor.constraint(equalTo: topAnchor, constant: -4),
      badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),
    ])
    addInteraction(UIPointerInteraction(delegate: self))
    updateSelection()
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    UIPointerStyle(effect: .hover(UITargetedPreview(view: contentView),
                                  preferredTintMode: .overlay,
                                  prefersShadow: false,
                                  prefersScaledContent: false))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateSelection()
  }

  private func updateSelection() {
    ring.isHidden = !isSelected
    badge.isHidden = !isSelected
    ring.layer.borderColor = TKMStyle.Color.label.resolvedColor(with: traitCollection).cgColor
    badge.backgroundColor = TKMStyle.Color.label
    badge.tintColor = TKMStyle.Color.background
    badge.layer.borderColor = TKMStyle.Color.background.resolvedColor(with: traitCollection)
      .cgColor
    accessibilityTraits = isSelected ? [.button, .selected] : .button
  }
}

private class LessonPickerHeaderView: UICollectionReusableView {
  private let label = UILabel()

  var title: String? {
    didSet {
      label.attributedText = NSAttributedString(string: (title ?? "").uppercased(), attributes: [
        .font: UIFont.systemFont(ofSize: 12, weight: .bold),
        .foregroundColor: TKMStyle.Color.grey33,
        .kern: 1.6,
      ])
    }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

// "N selected" and the Start lessons button, over a paper bar along the bottom.
private class LessonPickerBottomBar: UIView {
  let startButton = UIButton(type: .system)
  private let countLabel = UILabel()

  var count = 0 {
    didSet { update() }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.background.withAlphaComponent(0.96)
    let border = UIView()
    border.backgroundColor = TKMStyle.Color.grey80
    border.translatesAutoresizingMaskIntoConstraints = false
    addSubview(border)

    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = TKMStyle.Color.accent
    config.baseForegroundColor = .white
    config.cornerStyle = .fixed
    config.background.cornerRadius = 16
    config.image = UIImage(systemName: "arrow.right",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                          weight: .bold))
    config.imagePlacement = .trailing
    config.imagePadding = 8
    config.contentInsets = .init(top: 0, leading: 26, bottom: 0, trailing: 26)
    config.attributedTitle = AttributedString("Start lessons", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 16, weight: .bold),
    ]))
    startButton.configuration = config
    startButton.isPointerInteractionEnabled = true
    startButton.translatesAutoresizingMaskIntoConstraints = false
    addSubview(startButton)

    countLabel.translatesAutoresizingMaskIntoConstraints = false
    countLabel.adjustsFontForContentSizeCategory = true
    addSubview(countLabel)

    let contentGuide = UILayoutGuide()
    addLayoutGuide(contentGuide)
    let preferredWidth = contentGuide.widthAnchor
      .constraint(equalTo: safeAreaLayoutGuide.widthAnchor,
                  constant: -32)
    preferredWidth.priority = .defaultHigh

    NSLayoutConstraint.activate([
      border.topAnchor.constraint(equalTo: topAnchor),
      border.leadingAnchor.constraint(equalTo: leadingAnchor),
      border.trailingAnchor.constraint(equalTo: trailingAnchor),
      border.heightAnchor.constraint(equalToConstant: 1),
      contentGuide.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
      preferredWidth,
      contentGuide.widthAnchor.constraint(lessThanOrEqualToConstant: kMaxReadableWidth),
      contentGuide.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor,
                                            constant: 16),
      contentGuide.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor,
                                             constant: -16),
      startButton.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      startButton.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor),
      startButton.heightAnchor.constraint(equalToConstant: 54),
      startButton.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
      countLabel.leadingAnchor.constraint(equalTo: contentGuide.leadingAnchor),
      countLabel.trailingAnchor.constraint(lessThanOrEqualTo: startButton.leadingAnchor,
                                           constant: -12),
      countLabel.centerYAnchor.constraint(equalTo: startButton.centerYAnchor),
    ])
    update()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func update() {
    startButton.isEnabled = count > 0
    let text = NSMutableAttributedString()
    if count == 0 {
      let prompt = SubjectCatalogueHelpers.isRunningOnMac ? "Click to select" : "Tap to select"
      text.append(NSAttributedString(string: prompt, attributes: [
        .font: UIFont.systemFont(ofSize: 15),
        .foregroundColor: TKMStyle.Color.grey33,
      ]))
    } else {
      text.append(NSAttributedString(string: "\(count)", attributes: [
        .font: UIFont.systemFont(ofSize: 20, weight: .black),
        .foregroundColor: TKMStyle.Color.label,
      ]))
      text.append(NSAttributedString(string: " selected", attributes: [
        .font: UIFont.systemFont(ofSize: 15),
        .foregroundColor: TKMStyle.Color.grey33,
      ]))
    }
    countLabel.attributedText = text
    countLabel.accessibilityLabel = count == 0 ? "No lessons selected" : "\(count) selected"
  }
}

// Banner shown at the top of the lesson picker while the alternate-readings filter is active.
private class LessonPickerFilterBanner: UIView {
  var onShowAll: (() -> Void)?

  var hiddenCount = 0 {
    didSet { update() }
  }

  private let card = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let subtitleLabel = UILabel()
  private let showAllButton = UIButton(type: .system)

  override init(frame: CGRect) {
    super.init(frame: frame)
    accessibilityIdentifier = "lessonPickerFilterBanner"
    backgroundColor = TKMStyle.Color.background.withAlphaComponent(0.96)

    card.backgroundColor = TKMStyle.Color.cellBackground
    card.layer.cornerRadius = 14
    card.layer.borderWidth = 1
    TKMStyle.addShadowToView(card, offset: 2, opacity: 0.08, radius: 6)
    card.translatesAutoresizingMaskIntoConstraints = false
    addSubview(card)

    iconView.image = UIImage(systemName: "line.3.horizontal.decrease.circle.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 20,
                                                                            weight: .medium))
    iconView.tintColor = TKMStyle.vocabularyColor1
    iconView.contentMode = .scaleAspectFit
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

    titleLabel.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
    titleLabel.textColor = TKMStyle.Color.label
    titleLabel.numberOfLines = 0

    subtitleLabel.font = UIFont.systemFont(ofSize: 12)
    subtitleLabel.textColor = TKMStyle.Color.grey33
    subtitleLabel.text = "Hiding alternate & irregular kanji readings"
    subtitleLabel.numberOfLines = 0

    let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    textStack.axis = .vertical
    textStack.spacing = 2

    var buttonConfig = UIButton.Configuration.plain()
    buttonConfig.baseForegroundColor = TKMStyle.Color.accent
    buttonConfig.contentInsets = .init(top: 6, leading: 10, bottom: 6, trailing: 6)
    buttonConfig.attributedTitle = AttributedString("Show all", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
    ]))
    showAllButton.configuration = buttonConfig
    showAllButton.accessibilityIdentifier = "lessonPickerShowAllButton"
    showAllButton.setContentHuggingPriority(.required, for: .horizontal)
    showAllButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    showAllButton.addAction(UIAction { [weak self] _ in
      self?.onShowAll?()
    }, for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [iconView, textStack, showAllButton])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(row)

    NSLayoutConstraint.activate([
      card.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      card.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 16),
      card.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16),
      card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      row.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
      row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
      row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
      row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
    ])

    updateColors()
    update()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 14).cgPath
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateColors()
  }

  private func updateColors() {
    card.layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }

  private func update() {
    titleLabel.text = hiddenCount == 0 ? "No vocab hidden" : "\(hiddenCount) vocab hidden"
  }
}
