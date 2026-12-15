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

import SnapshotTesting
@testable import Tsurukame
import UIKit
import WaniKaniAPI
import XCTest

final class SubjectAndCatalogueSnapshotTests: SnapshotTestCase {
  func testSubjectDetailsRadicalWithImage() {
    let radicalId: Int64 = 8790
    var radical = TKMSubject()
    radical.id = radicalId
    radical.level = 24
    radical.japanese = ""
    var meaning = TKMMeaning()
    meaning.meaning = "Stick"
    meaning.type = .primary
    radical.meanings = [meaning]
    radical.radical.mnemonic = "This <radical>stick</radical> radical uses a custom image."
    radical.radical.hasCharacterImageFile_p = true

    fakeClient.subjectsById[radicalId] = radical
    RadicalCharacterImages.stubbedImages = [radicalId: Self.stubRadicalImage]

    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: radical)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testSubjectDetailsKanji() {
    let kanji = fakeClient.getSubject(id: 743)!
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: kanji)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testSubjectDetailsVocabularyWithNotesAndStats() {
    let vocab = fakeClient.getSubject(id: 3864)!

    var studyMaterial = TKMStudyMaterials()
    studyMaterial.subjectID = vocab.id
    studyMaterial.meaningNote = "Used for emphasis when speaking about oneself."
    studyMaterial.readingNote = "Mixed kun'yomi and on'yomi reading."
    studyMaterial.meaningSynonyms = ["Me Myself"]
    fakeClient.studyMaterialsBySubjectId[vocab.id] = studyMaterial

    var assignment = TKMAssignment()
    assignment.subjectID = vocab.id
    assignment.subjectType = .vocabulary
    assignment.srsStageNumber = 5
    assignment.startedAt = Int32(Self.fixedNow.timeIntervalSince1970 - 14 * 86400)
    assignment.passedAt = Int32(Self.fixedNow.timeIntervalSince1970 - 3 * 86400)
    assignment.availableAt = Int32(Self.fixedNow.timeIntervalSince1970 + 4 * 86400)
    fakeClient.assignmentsBySubjectId[vocab.id] = assignment

    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: vocab)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testLevelCatalogue() {
    let vc = StoryboardScene.SubjectsByLevel.initialScene.instantiate()
    vc.setup(services: services, level: 24, showAnswers: true)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }

  func testRemainingSubjects() {
    let vc = StoryboardScene.SubjectsRemaining.initialScene.instantiate()
    vc.setup(services: services, level: 24)
    verifySnapshot(of: wrapInNavigationController(vc), named: "light", style: .light)
  }
}
