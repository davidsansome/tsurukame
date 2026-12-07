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
private let kTileHeight: CGFloat = 84
private let kTileSpacing: CGFloat = 8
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
  private var filterToggleButton: UIButton?
  private var filterStackView: UIStackView?
  private var isFilterEnabled = false

  private var collectionView: UICollectionView!
  private let bottomBar = LessonPickerBottomBar()

  func setup(services: TKMServices) {
    self.services = services
  }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.title = "Lesson picker"
    navigationItem.largeTitleDisplayMode = .always

    if Settings.filterVocabularyWithKnownReadings {
      setupFilterButtonIcon()
      updateFilterButtonIcon()
    }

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

    bottomBar.startButton.addAction(UIAction { [unowned self] _ in
      self.perform(segue: StoryboardSegue.LessonPicker.startCustomLessons, sender: self)
    }, for: .touchUpInside)
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(bottomBar)

    NSLayoutConstraint.activate([
      collectionView.topAnchor.constraint(equalTo: view.topAnchor),
      collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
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

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)

    // Show tooltip on first visit
    if Settings.filterVocabularyWithKnownReadings && !Settings.seenVocabularyFilterTooltip {
      Settings.seenVocabularyFilterTooltip = true
      // Delay slightly so the view is fully loaded
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.showFilterInfo()
      }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Keep the last row clear of the bottom bar.
    let inset = bottomBar.frame.height - view.safeAreaInsets.bottom
    if collectionView.contentInset.bottom != inset {
      collectionView.contentInset.bottom = inset
      collectionView.verticalScrollIndicatorInsets.bottom = inset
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

  // MARK: - Filter Toggle

  @objc private func toggleFilter() {
    isFilterEnabled.toggle()

    // Update button icon
    updateFilterButtonIcon()

    // Reload data
    groups.removeAll()
    selectedItems.removeAll()
    loadGroups()
    collectionView.reloadData()
    updateSelection()
  }

  @objc private func showFilterInfo() {
    let alert = UIAlertController(title: "Vocabulary Filter",
                                  message: """
                                  When enabled, hides vocabulary items with irregular readings.

                                  Only vocabulary where all kanji use their learned primary readings (SRS Guru+) will appear.

                                  Vocabulary with only kana is always shown.
                                  """,
                                  preferredStyle: .alert)

    alert.addAction(UIAlertAction(title: "Got it", style: .default))

    present(alert, animated: true)
  }

  private func setupFilterButtonIcon() {
    let filterButton = UIButton(type: .system)
    filterButton.setImage(UIImage(systemName: "line.3.horizontal.decrease.circle"), for: .normal)
    filterButton.tintColor = .white
    filterButton.setTitleColor(.white, for: .normal)

    filterButton.addTarget(self, action: #selector(toggleFilter), for: .touchUpInside)
    filterButton.accessibilityLabel = "Filter vocabulary"

    let infoButton = UIButton(type: .system)
    infoButton.setImage(UIImage(systemName: "info.circle"), for: .normal)
    infoButton.addTarget(self, action: #selector(showFilterInfo), for: .touchUpInside)
    infoButton.accessibilityLabel = "Filter information"
    infoButton.tintColor = .white

    let stackView = UIStackView(arrangedSubviews: [filterButton, infoButton])
    stackView.axis = .horizontal
    stackView.spacing = 32
    stackView.alignment = .center
    stackView.isLayoutMarginsRelativeArrangement = true
    stackView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0,
                                                                 trailing: 10)

    navigationItem.rightBarButtonItem = UIBarButtonItem(customView: stackView)
    filterToggleButton = filterButton
    filterStackView = stackView
  }

  private func updateFilterButtonIcon() {
    let activeColor = UIColor(red: 165 / 255, green: 80 / 255, blue: 167 / 255, alpha: 1.0)

    filterToggleButton?.setImage(UIImage(systemName: isFilterEnabled ?
        "line.3.horizontal.decrease.circle.fill" :
        "line.3.horizontal.decrease.circle"), for: .normal)
    filterToggleButton?.setTitle(isFilterEnabled ? " Hidden vocabulary" : "", for: .normal)
    filterToggleButton?.tintColor = isFilterEnabled ? activeColor : .white
    filterToggleButton?.setTitleColor(isFilterEnabled ? activeColor : .white, for: .normal)

    filterStackView?.spacing = isFilterEnabled ? 8 : 32
  }

  // MARK: - Data

  private func loadGroups() {
    let assignments = services.localCachingClient.getNonExcludedAssignments()
    var reviewItems = ReviewItem.readyForLessons(assignments: assignments,
                                                 localCachingClient: services.localCachingClient)
    let learnedKanjiSubjects = services.localCachingClient.getLearnedKanjiSubjects()

    if Settings.filterVocabularyWithKnownReadings && isFilterEnabled {
      reviewItems = filterVocabularyWithKnownReadings(reviewItems: reviewItems,
                                                      learnedKanjis: learnedKanjiSubjects)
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

  // MARK: - filterVocabularyWithKnownReadings

  /// Keeps radicals, kanji and kana-only vocabulary untouched. Vocabulary with kanji is kept only
  /// when all its kanji are learned and one of its primary readings can be built by reading each
  /// kanji with its learned (primary) reading, allowing okurigana, rendaku and gemination.
  private func filterVocabularyWithKnownReadings(reviewItems: [ReviewItem],
                                                 learnedKanjis: [TKMSubject]) -> [ReviewItem] {
    var vocabulary: [ReviewItem] = []
    var radicalsAndKanjis: [ReviewItem] = []
    // Primary reading of each learned kanji, keyed by the kanji character.
    var kanjiReadings: [String: String] = [:]

    for subject in learnedKanjis {
      if let reading = subject.readings.first(where: { $0.isPrimary })?.reading {
        kanjiReadings[subject.slug] = reading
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

      // Nil when the word has a kanji that is not learned, or a character that cannot be read.
      guard let segments = readingSegments(of: vocabularySubject.slug,
                                           kanjiReadings: kanjiReadings) else {
        continue
      }

      let vocabularyReadings = vocabularySubject.readings
        .filter(\TKMReading.isPrimary)
        .map(\TKMReading.reading)

      if vocabularyReadings.contains(where: { readingMatches(Substring($0), segments: segments) }) {
        filteredVocabulary.append(vocab)
      }
    }

    return radicalsAndKanjis + filteredVocabulary
  }

  // MARK: - Reading matching

  /// A piece of the expected reading of a word.
  private struct ReadingSegment {
    /// Hiragana reading of this piece.
    let text: String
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

  /// Builds the expected reading of `word` piece by piece: kanji use their learned reading,
  /// hiragana (okurigana) are kept as they are and katakana are converted to hiragana.
  /// Returns nil when the word has a kanji that is not learned or a character that cannot be read.
  private func readingSegments(of word: String,
                               kanjiReadings: [String: String]) -> [ReadingSegment]? {
    var segments: [ReadingSegment] = []
    var lastKanjiReading: String?

    for character in word {
      if character == "々" {
        // Iteration mark: repeats the reading of the previous kanji.
        guard let reading = lastKanjiReading else { return nil }
        segments.append(ReadingSegment(text: reading, isKanji: true))
      } else if let reading = kanjiReadings[String(character)] {
        segments.append(ReadingSegment(text: reading, isKanji: true))
        lastKanjiReading = reading
      } else if let kana = hiragana(from: character) {
        segments.append(ReadingSegment(text: kana, isKanji: false))
      } else if character == "〜" || character == "～" {
        // Wave dash used to mark prefixes and suffixes: it has no reading.
        continue
      } else {
        return nil
      }
    }

    return segments
  }

  private func hiragana(from character: Character) -> String? {
    guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
      return nil
    }

    switch scalar.value {
    case 0x3041 ... 0x3096: // Hiragana
      return String(character)
    case 0x30FC: // Prolonged sound mark, readings keep it as is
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
  private func readingMatches(_ reading: Substring, segments: [ReadingSegment],
                              index: Int = 0) -> Bool {
    guard index < segments.count else {
      return reading.isEmpty
    }

    let segment = segments[index]
    var forms = [segment.text]

    if segment.isKanji, index > 0, let first = segment.text.first,
       let voiced = Self.voicedForms[first] {
      forms += voiced.map { String($0) + segment.text.dropFirst() }
    }

    if segment.isKanji, index + 1 < segments.count,
       let nextOnset = segments[index + 1].text.first,
       Self.geminationFollowers.contains(nextOnset) {
      forms += forms.compactMap { geminatedForm(of: $0) }
    }

    for form in forms where reading.hasPrefix(form) {
      if readingMatches(reading.dropFirst(form.count), segments: segments, index: index + 1) {
        return true
      }
    }

    return false
  }

  private func geminatedForm(of form: String) -> String? {
    if form.hasSuffix("じゅう") {
      return String(form.dropLast()) + "っ"
    }
    guard let last = form.last, "くきつち".contains(last) else {
      return nil
    }
    return String(form.dropLast()) + "っ"
  }

  private func updateSelection() {
    bottomBar.count = selectedItems.count
  }

  // MARK: - Layout

  private func makeLayout() -> UICollectionViewLayout {
    // Each tile is padded by half the spacing, so the section is inset by that much less.
    let halfSpacing = kTileSpacing / 2
    let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(kColumns)),
                                          heightDimension: .fractionalHeight(1))
    let item = NSCollectionLayoutItem(layoutSize: itemSize)
    item.contentInsets = .init(top: halfSpacing, leading: halfSpacing, bottom: halfSpacing,
                               trailing: halfSpacing)
    let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                           heightDimension: .absolute(kTileHeight + kTileSpacing))
    let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
    let section = NSCollectionLayoutSection(group: group)
    section.contentInsets = .init(top: 0, leading: 16 - halfSpacing, bottom: 14 - halfSpacing,
                                  trailing: 16 - halfSpacing)
    let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                            heightDimension: .estimated(30))
    let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize,
                                                             elementKind: kSectionHeaderKind,
                                                             alignment: .top)
    section.boundarySupplementaryItems = [header]
    return UICollectionViewCompositionalLayout(section: section)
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
}

// A subject in its type's colour, with its primary meaning underneath. When selected it gets an
// ink ring and a check badge.
private class LessonPickerTileCell: UICollectionViewCell {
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
    contentView.layer.cornerRadius = 16
    contentView.layer.cornerCurve = .continuous

    // The ring sits outside the tile with a gap of paper between them.
    ring.layer.cornerRadius = 21
    ring.layer.cornerCurve = .continuous
    ring.layer.borderWidth = 2
    ring.isUserInteractionEnabled = false
    ring.translatesAutoresizingMaskIntoConstraints = false
    insertSubview(ring, at: 0)

    japaneseLabel.font = UIFont(name: TKMStyle.japaneseFontName, size: 26)
    japaneseLabel.textColor = .white
    japaneseLabel.textAlignment = .center
    japaneseLabel.adjustsFontSizeToFitWidth = true
    japaneseLabel.minimumScaleFactor = 0.5
    meaningLabel.font = UIFont.systemFont(ofSize: 11, weight: .medium)
    meaningLabel.textColor = .white
    meaningLabel.textAlignment = .center
    meaningLabel.lineBreakMode = .byTruncatingTail
    let stack = UIStackView(arrangedSubviews: [japaneseLabel, meaningLabel])
    stack.axis = .vertical
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(stack)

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
      stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
      stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
      badge.widthAnchor.constraint(equalToConstant: 22),
      badge.heightAnchor.constraint(equalToConstant: 22),
      badge.topAnchor.constraint(equalTo: topAnchor, constant: -4),
      badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),
    ])
    updateSelection()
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
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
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
    startButton.translatesAutoresizingMaskIntoConstraints = false
    addSubview(startButton)

    countLabel.translatesAutoresizingMaskIntoConstraints = false
    countLabel.adjustsFontForContentSizeCategory = true
    addSubview(countLabel)

    NSLayoutConstraint.activate([
      border.topAnchor.constraint(equalTo: topAnchor),
      border.leadingAnchor.constraint(equalTo: leadingAnchor),
      border.trailingAnchor.constraint(equalTo: trailingAnchor),
      border.heightAnchor.constraint(equalToConstant: 1),
      startButton.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      startButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      startButton.heightAnchor.constraint(equalToConstant: 54),
      startButton.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
      countLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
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
      text.append(NSAttributedString(string: "Tap to select", attributes: [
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
