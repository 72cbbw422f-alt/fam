import XCTest
@testable import Familjen

@MainActor
final class HealthStoreTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenHealthTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testHealthRecordDecodesLegacySnapshotWithoutReminderOffsets() throws {
        let id = UUID()
        let familyID = UUID()
        let memberID = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let legacyRecord: [String: Any] = [
            "id": id.uuidString,
            "familyID": familyID.uuidString,
            "memberID": memberID.uuidString,
            "type": "appointment",
            "title": "Äldre vårdbesök",
            "startsAt": date.timeIntervalSinceReferenceDate,
            "status": "planned",
            "visibility": "personal",
            "createdAt": date.timeIntervalSinceReferenceDate,
            "updatedAt": date.timeIntervalSinceReferenceDate
        ]
        let data = try JSONSerialization.data(withJSONObject: legacyRecord)
        let decoded = try JSONDecoder().decode(HealthRecord.self, from: data)

        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.title, "Äldre vårdbesök")
        XCTAssertEqual(decoded.reminderOffsets, [604_800, 86_400])
    }

    func testHealthDataPersistsAcrossStoreReload() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let member = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdcentral", startsAt: now, clinic: "Hudiksvalls hälsocentral",
            latitude: 61.7284, longitude: 17.1057, visibility: .sharedSummary
        )
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel A",
            prescriptionValidUntil: now.addingTimeInterval(90 * 86_400),
            remainingRepeats: 2, renewalDueAt: now, renewalStatus: .due
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel A", dueAt: now
        )
        let information = HealthProfileInformation(
            familyID: familyID, memberID: member.id, type: .allergy,
            title: "Pollen", details: "Registrerad uppgift"
        )
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: now
        )

        store.saveHealthRecord(record)
        store.saveHealthPrescription(prescription)
        store.saveMedicationPickup(pickup)
        store.saveHealthProfileInformation(information)
        store.saveHealthReminder(reminder)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.healthRecords.map(\.id), [record.id])
        XCTAssertEqual(reloaded.healthRecords.first?.title, record.title)
        XCTAssertEqual(reloaded.healthRecords.first?.latitude, 61.7284)
        XCTAssertEqual(reloaded.healthRecords.first?.longitude, 17.1057)
        XCTAssertEqual(reloaded.healthPrescriptions.map(\.id), [prescription.id])
        XCTAssertEqual(reloaded.healthPrescriptions.first?.renewalStatus, .due)
        XCTAssertEqual(reloaded.medicationPickups.map(\.id), [pickup.id])
        XCTAssertEqual(reloaded.medicationPickups.first?.prescriptionID, prescription.id)
        XCTAssertEqual(reloaded.healthProfileInformation.map(\.id), [information.id])
        XCTAssertEqual(reloaded.healthProfileInformation.first?.type, .allergy)
        XCTAssertEqual(reloaded.healthReminders.count, 3)
        XCTAssertTrue(reloaded.healthReminders.contains { $0.id == reminder.id && $0.targetType == .custom })
        XCTAssertTrue(reloaded.healthReminders.contains { $0.targetID == prescription.id && $0.targetType == .prescriptionRenewal })
    }


    func testHealthWritesRollBackAllRelatedStateWhenPersistenceFails() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        // Replace the snapshot directory with a regular file so subsequent
        // snapshot writes fail after each in-memory mutation has occurred.
        try FileManager.default.removeItem(at: directory)
        try Data("preserve".utf8).write(to: directory)

        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date
        )
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            renewalDueAt: date, renewalStatus: .due
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: date
        )
        let information = HealthProfileInformation(
            familyID: familyID, memberID: member.id, type: .allergy,
            title: "Allergi", details: "Test"
        )
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: date
        )

        store.saveHealthRecord(record)
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertNotNil(store.persistenceError)

        store.saveHealthPrescription(prescription)
        XCTAssertTrue(store.healthPrescriptions.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)

        store.saveMedicationPickup(pickup)
        XCTAssertTrue(store.medicationPickups.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)

        store.saveHealthProfileInformation(information)
        XCTAssertTrue(store.healthProfileInformation.isEmpty)

        store.saveHealthReminder(reminder)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "preserve")
    }

    func testHealthRecordRejectsIncompleteOrOutOfRangeCoordinates() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        let incomplete = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Ofullständig plats", startsAt: date, latitude: 61.7
        )
        let outOfRange = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Ogiltig plats", startsAt: date, latitude: 120, longitude: 17
        )
        let nonFinite = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Icke ändligt värde", startsAt: date, latitude: .nan, longitude: 17
        )

        store.saveHealthRecord(incomplete)
        store.saveHealthRecord(outOfRange)
        store.saveHealthRecord(nonFinite)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testPrescriptionRenewalAndMedicationPickupHaveIndependentStatuses() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel B",
            renewalStatus: .requested
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel B", dueAt: date, status: .collected
        )

        store.saveHealthPrescription(prescription)
        store.saveMedicationPickup(pickup)

        XCTAssertEqual(store.healthPrescriptions.first?.renewalStatus, .requested)
        XCTAssertEqual(store.medicationPickups.first?.status, .collected)
    }

    func testHealthReminderRequiresMatchingLinkedTarget() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Vårdbesök", startsAt: date
        )
        store.saveHealthRecord(record)

        let missingRecordTarget = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .record,
            targetID: UUID(), title: "Saknat ärende", firesAt: date
        )
        let wrongMemberTarget = HealthReminder(
            familyID: familyID, memberID: child.id, targetType: .record,
            targetID: record.id, title: "Fel familjemedlem", firesAt: date
        )
        let missingPrescriptionTarget = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .prescriptionRenewal,
            targetID: nil, title: "Saknat recept", firesAt: date
        )
        let customReminder = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: date
        )

        store.saveHealthReminder(missingRecordTarget)
        store.saveHealthReminder(wrongMemberTarget)
        store.saveHealthReminder(missingPrescriptionTarget)
        store.saveHealthReminder(customReminder)

        XCTAssertEqual(store.healthReminders.map(\.id), [customReminder.id])
        XCTAssertNil(store.persistenceError)
    }

    func testDeletingHealthRecordRemovesLinkedCalendarItemAndRecordReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date, visibility: .sharedSummary
        )
        let linkedReminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .record,
            targetID: record.id, title: "Vårdbesök", firesAt: date
        )
        let unrelatedReminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: date
        )
        store.saveHealthRecord(record)
        store.saveHealthReminder(linkedReminder)
        store.saveHealthReminder(unrelatedReminder)
        XCTAssertEqual(store.items.count, 1)

        store.deleteHealthRecord(record.id)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.healthReminders.map(\.id), [unrelatedReminder.id])
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.healthRecords.isEmpty)
        XCTAssertTrue(reloaded.items.isEmpty)
        XCTAssertEqual(reloaded.healthReminders.map(\.id), [unrelatedReminder.id])
    }

    func testDeletingPrescriptionDetachesPickupHistoryAndRemovesRenewalReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel E",
            renewalDueAt: dueDate, renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel E", dueAt: dueDate.addingTimeInterval(86_400)
        )
        store.saveMedicationPickup(pickup)
        XCTAssertEqual(store.healthReminders.count, 2)

        store.deleteHealthPrescription(prescription.id)

        XCTAssertTrue(store.healthPrescriptions.isEmpty)
        XCTAssertEqual(store.medicationPickups.count, 1)
        XCTAssertNil(store.medicationPickups.first?.prescriptionID)
        XCTAssertEqual(store.healthReminders.count, 1)
        XCTAssertEqual(store.healthReminders.first?.targetType, .medicationPickup)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.healthPrescriptions.isEmpty)
        XCTAssertNil(reloaded.medicationPickups.first?.prescriptionID)
        XCTAssertEqual(reloaded.healthReminders.count, 1)
    }

    func testSavingLinkedReminderReplacesDuplicateTargetAndStatusChangeRemovesAll() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            renewalDueAt: dueDate, renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)

        let duplicate = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .prescriptionRenewal,
            targetID: prescription.id, title: "Extra receptpåminnelse",
            firesAt: dueDate.addingTimeInterval(3_600)
        )
        store.saveHealthReminder(duplicate)

        XCTAssertEqual(
            store.healthReminders.filter {
                $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
            }.count,
            1
        )
        XCTAssertTrue(store.healthReminders.contains { $0.id == duplicate.id })

        var renewed = prescription
        renewed.renewalStatus = .renewed
        store.saveHealthPrescription(renewed)

        XCTAssertFalse(store.healthReminders.contains {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
        })
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: dueDate
        )
        store.saveMedicationPickup(pickup)
        let pickupDuplicate = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .medicationPickup,
            targetID: pickup.id, title: "Extra uthämtningspåminnelse",
            firesAt: dueDate.addingTimeInterval(7_200)
        )
        store.saveHealthReminder(pickupDuplicate)
        XCTAssertEqual(
            store.healthReminders.filter {
                $0.targetType == .medicationPickup && $0.targetID == pickup.id
            }.count,
            1
        )

        var cancelledPickup = pickup
        cancelledPickup.status = .cancelled
        store.saveMedicationPickup(cancelledPickup)
        XCTAssertFalse(store.healthReminders.contains {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        })

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertFalse(reloaded.healthReminders.contains {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
        })
        XCTAssertFalse(reloaded.healthReminders.contains {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        })
    }

    func testPrescriptionAndPickupCreateIndependentLinkedReminders() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let renewalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let pickupDate = renewalDate.addingTimeInterval(86_400)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel C",
            renewalDueAt: renewalDate, renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel C", dueAt: pickupDate
        )
        store.saveMedicationPickup(pickup)

        XCTAssertEqual(store.healthReminders.count, 2)
        XCTAssertTrue(store.healthReminders.contains {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id && $0.firesAt == renewalDate
        })
        XCTAssertTrue(store.healthReminders.contains {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id && $0.firesAt == pickupDate
        })

        var completedPickup = pickup
        completedPickup.status = .collected
        store.saveMedicationPickup(completedPickup)
        XCTAssertEqual(store.healthReminders.count, 1)
        XCTAssertEqual(store.healthReminders.first?.targetType, .prescriptionRenewal)

        var renewedPrescription = prescription
        renewedPrescription.renewalStatus = .renewed
        store.saveHealthPrescription(renewedPrescription)
        XCTAssertTrue(store.healthReminders.isEmpty)
    }

    func testPrescriptionReassignmentKeepsLinkedPickupAndReminderOwnershipAligned() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: owner.id, medicationName: "Läkemedel",
            renewalDueAt: dueDate, renewalStatus: .due, visibility: .personal
        )
        store.saveHealthPrescription(prescription)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: owner.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: dueDate, visibility: .personal
        )
        store.saveMedicationPickup(pickup)

        var reassigned = try XCTUnwrap(store.healthPrescriptions.first)
        reassigned.memberID = child.id
        reassigned.visibility = .sharedSummary
        store.saveHealthPrescription(reassigned)

        let savedPickup = try XCTUnwrap(store.medicationPickups.first)
        XCTAssertEqual(savedPickup.memberID, child.id)
        XCTAssertEqual(savedPickup.visibility, .sharedSummary)
        XCTAssertEqual(savedPickup.status, .planned)
        XCTAssertEqual(savedPickup.dueAt, dueDate)

        let pickupReminder = try XCTUnwrap(store.healthReminders.first {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        })
        XCTAssertEqual(pickupReminder.memberID, child.id)
        XCTAssertEqual(pickupReminder.visibility, .sharedSummary)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.medicationPickups.first?.memberID, child.id)
        XCTAssertEqual(reloaded.medicationPickups.first?.visibility, .sharedSummary)
        XCTAssertEqual(reloaded.healthReminders.first {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        }?.memberID, child.id)
    }

    func testUpdatingPrescriptionDoesNotDuplicateItsReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel D",
            renewalDueAt: Date(timeIntervalSince1970: 1_800_000_000), renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)
        let originalReminderID = try XCTUnwrap(store.healthReminders.first?.id)

        var updated = prescription
        updated.renewalDueAt = Date(timeIntervalSince1970: 1_800_086_400)
        store.saveHealthPrescription(updated)

        XCTAssertEqual(store.healthReminders.count, 1)
        XCTAssertEqual(store.healthReminders.first?.id, originalReminderID)
        XCTAssertEqual(store.healthReminders.first?.firesAt, updated.renewalDueAt)
    }

    func testInactivePrescriptionRenewalStatesRemoveLinkedReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel F",
            renewalDueAt: dueDate, renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)
        XCTAssertEqual(store.healthReminders.count, 1)

        var renewed = prescription
        renewed.renewalStatus = .renewed
        store.saveHealthPrescription(renewed)
        XCTAssertTrue(store.healthReminders.isEmpty)

        renewed.renewalStatus = .notRequired
        store.saveHealthPrescription(renewed)
        XCTAssertTrue(store.healthReminders.isEmpty)

        renewed.renewalStatus = .requested
        renewed.renewalDueAt = nil
        store.saveHealthPrescription(renewed)
        XCTAssertTrue(store.healthReminders.isEmpty)
    }


    func testHealthDataRejectsUnknownFamilyMember() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let familyID = try XCTUnwrap(store.family?.id)
        let invalidRecord = HealthRecord(
            familyID: familyID, memberID: UUID(), type: .followUp,
            title: "Ogiltig", startsAt: .now
        )

        store.saveHealthRecord(invalidRecord)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testHealthRecordCannotClaimOrHijackUnrelatedCalendarItem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveCalendarItem(
            id: nil, title: "Familjeaktivitet", details: nil, startsAt: date,
            kind: .event, memberIDs: [member.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let unrelatedItem = try XCTUnwrap(store.items.first)

        let forgedRecord = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Försök att kapa kalenderpost", startsAt: date,
            calendarItemID: unrelatedItem.id
        )
        store.saveHealthRecord(forgedRecord)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertEqual(store.items.first?.id, unrelatedItem.id)
        XCTAssertEqual(store.items.first?.title, "Familjeaktivitet")

        let legitimateRecord = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date.addingTimeInterval(3_600)
        )
        store.saveHealthRecord(legitimateRecord)
        let savedRecord = try XCTUnwrap(store.healthRecords.first)
        let legitimateCalendarID = try XCTUnwrap(savedRecord.calendarItemID)

        var tamperedUpdate = savedRecord
        tamperedUpdate.calendarItemID = unrelatedItem.id
        tamperedUpdate.title = "Uppdaterat vårdbesök"
        store.saveHealthRecord(tamperedUpdate)

        XCTAssertEqual(store.healthRecords.count, 1)
        XCTAssertEqual(store.healthRecords.first?.calendarItemID, legitimateCalendarID)
        XCTAssertEqual(store.items.first(where: { $0.id == unrelatedItem.id })?.title, "Familjeaktivitet")
        XCTAssertEqual(store.items.first(where: { $0.id == legitimateCalendarID })?.title, "Uppdaterat vårdbesök")
    }

    func testRecordLinkedReminderFollowsMemberAndVisibilityChanges() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .followUp,
            title: "Uppföljning", startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            visibility: .personal
        )
        store.saveHealthRecord(record)
        let reminder = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .record,
            targetID: record.id, title: "Förbered uppföljning",
            firesAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthReminder(reminder)

        var reassigned = try XCTUnwrap(store.healthRecords.first)
        reassigned.memberID = child.id
        reassigned.visibility = .sharedSummary
        store.saveHealthRecord(reassigned)

        let savedReminder = try XCTUnwrap(store.healthReminders.first)
        XCTAssertEqual(savedReminder.memberID, child.id)
        XCTAssertEqual(savedReminder.visibility, .sharedSummary)
        XCTAssertEqual(savedReminder.targetID, record.id)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.healthReminders.first?.memberID, child.id)
        XCTAssertEqual(reloaded.healthReminders.first?.visibility, .sharedSummary)
    }

    func testHealthAppointmentCreatesUpdatesAndDeletesLinkedCalendarItem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdcentral", startsAt: start, address: "Storgatan 1",
            latitude: 61.7284, longitude: 17.1057,
            reminderOffsets: [604_800, 86_400]
        )

        store.saveHealthRecord(record)
        let saved = try XCTUnwrap(store.healthRecords.first)
        let linkedID = try XCTUnwrap(saved.calendarItemID)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.id, linkedID)
        XCTAssertEqual(store.items.first?.kind, .healthVisit)
        XCTAssertEqual(store.items.first?.memberIDs, [member.id])
        XCTAssertEqual(store.items.first?.reminderOffsets, [604_800, 86_400])
        XCTAssertEqual(store.items.first?.latitude, record.latitude)
        XCTAssertEqual(store.items.first?.longitude, record.longitude)

        record = saved
        record.title = "Vårdcentral – ändrad"
        record.startsAt = start.addingTimeInterval(3_600)
        store.saveHealthRecord(record)

        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.id, linkedID)
        XCTAssertEqual(store.items.first?.title, "Vårdcentral – ändrad")

        store.deleteHealthRecord(saved.id)
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testCalendarReassignmentKeepsLinkedHealthReminderOwnershipAligned() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            visibility: .personal
        )
        store.saveHealthRecord(record)
        let linkedItem = try XCTUnwrap(store.items.first)
        store.saveHealthReminder(HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .record,
            targetID: record.id, title: "Förbered besöket",
            firesAt: Date(timeIntervalSince1970: 1_799_000_000),
            visibility: .personal
        ))

        store.saveCalendarItem(
            id: linkedItem.id, title: "Vårdbesök för Cleo", details: nil,
            startsAt: linkedItem.startsAt, kind: .healthVisit, memberIDs: [child.id],
            isForEveryone: false, responsibleMemberID: nil, recurring: false,
            reminderOffsets: [], location: nil
        )

        XCTAssertEqual(store.healthRecords.first?.memberID, child.id)
        XCTAssertEqual(store.healthReminders.first?.memberID, child.id)
        XCTAssertEqual(store.healthReminders.first?.visibility, .personal)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.healthReminders.first?.memberID, child.id)
        XCTAssertEqual(reloaded.healthReminders.first?.visibility, .personal)
    }

    func testCalendarEditAndDeleteStayConsistentWithHealthRecord() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Ursprungligt besök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let linkedItem = try XCTUnwrap(store.items.first)
        let movedDate = linkedItem.startsAt.addingTimeInterval(86_400)

        store.saveCalendarItem(
            id: linkedItem.id, title: "Flyttat besök", details: "Ny anteckning",
            startsAt: movedDate, kind: .healthVisit, memberIDs: [member.id],
            isForEveryone: false, responsibleMemberID: nil, recurring: false,
            reminderOffsets: [86_400], location: "Ny mottagning"
        )

        XCTAssertEqual(store.healthRecords.first?.title, "Flyttat besök")
        XCTAssertEqual(store.healthRecords.first?.startsAt, movedDate)
        XCTAssertEqual(store.healthRecords.first?.notes, "Ny anteckning")
        XCTAssertEqual(store.healthRecords.first?.location, "Ny mottagning")
        XCTAssertEqual(store.healthRecords.first?.latitude, linkedItem.latitude)
        XCTAssertEqual(store.healthRecords.first?.longitude, linkedItem.longitude)

        store.deleteItem(try XCTUnwrap(store.items.first))
        XCTAssertEqual(store.healthRecords.count, 1)
        XCTAssertEqual(store.healthRecords.first?.status, .cancelled)
        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertTrue(store.items.isEmpty)
    }


    func testPrivateHealthNoteDoesNotCreateCalendarItem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let note = HealthRecord(
            familyID: familyID, memberID: member.id, type: .note,
            title: "Privat anteckning", startsAt: .now
        )

        store.saveHealthRecord(note)

        XCTAssertEqual(store.healthRecords.count, 1)
        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertTrue(store.items.isEmpty)
    }


    func testPrivateHealthAppointmentsAreExcludedFromFamilyDashboardAndCalendar() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let privateRecord = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat besök", startsAt: Date.now.addingTimeInterval(86_400),
            visibility: .personal
        )
        let sharedRecord = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Delat besök", startsAt: Date.now.addingTimeInterval(172_800),
            visibility: .sharedSummary
        )
        store.saveHealthRecord(privateRecord)
        store.saveHealthRecord(sharedRecord)

        let dashboard = DashboardViewModel(store: store)
        await dashboard.load()
        let calendar = FamilyCalendarViewModel(store: store)
        await calendar.load()

        XCTAssertFalse(dashboard.upcomingItems.contains { $0.title == "Privat besök" })
        XCTAssertTrue(dashboard.upcomingItems.contains { $0.title == "Delat besök" })
        XCTAssertFalse(calendar.sourceItems.contains { $0.title == "Privat besök" })
        XCTAssertTrue(calendar.sourceItems.contains { $0.title == "Delat besök" })
    }


    func testCalendarEventPersistsMapCoordinatesAndDecodesWithoutThem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveCalendarItem(
            id: nil, title: "Möte", details: "Ta med handlingar",
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .appointment,
            memberIDs: [member.id], isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [3_600], location: "Hudiksvall",
            latitude: 61.7284, longitude: 17.1057
        )

        let saved = try XCTUnwrap(store.items.first)
        XCTAssertEqual(saved.latitude, 61.7284)
        XCTAssertEqual(saved.longitude, 17.1057)
        XCTAssertEqual(saved.details, "Ta med handlingar")

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.first?.latitude, 61.7284)
        XCTAssertEqual(reloaded.items.first?.longitude, 17.1057)

        var legacy = saved
        legacy.latitude = nil
        legacy.longitude = nil
        let decoded = try JSONDecoder().decode(FamilyItem.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(decoded.latitude)
        XCTAssertNil(decoded.longitude)
    }

    func testHealthRecordDecodesWhenOptionalMapCoordinatesAreAbsent() throws {
        let record = HealthRecord(
            familyID: UUID(), memberID: UUID(), type: .appointment,
            title: "Gammalt besök", startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            address: "Storgatan 1"
        )
        let encoded = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(HealthRecord.self, from: encoded)

        XCTAssertEqual(decoded.address, "Storgatan 1")
        XCTAssertNil(decoded.latitude)
        XCTAssertNil(decoded.longitude)
    }

    func testLegacySnapshotWithoutHealthFieldsLoadsEmptyHealthCollections() throws {
        let (_, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let familyID = UUID()
        let memberID = UUID()
        let legacyJSON = """
        {
          "family": { "id": "\(familyID.uuidString)", "name": "Familjen" },
          "members": [{
            "id": "\(memberID.uuidString)",
            "family_id": "\(familyID.uuidString)",
            "display_name": "Niklas",
            "role": "owner"
          }],
          "items": [],
          "shoppingItems": [],
          "notifications": [],
          "messages": []
        }
        """
        let fileURL = directory.appendingPathComponent("legacy.json")
        try Data(legacyJSON.utf8).write(to: fileURL)

        let reloaded = LocalFamilyStore(fileURL: fileURL)

        XCTAssertEqual(reloaded.family?.name, "Familjen")
        XCTAssertTrue(reloaded.healthRecords.isEmpty)
        XCTAssertTrue(reloaded.healthPrescriptions.isEmpty)
        XCTAssertTrue(reloaded.medicationPickups.isEmpty)
        XCTAssertTrue(reloaded.healthProfileInformation.isEmpty)
        XCTAssertTrue(reloaded.healthReminders.isEmpty)
        XCTAssertNil(reloaded.persistenceError)
    }
    func testDeletingMemberRemovesOwnedHealthDataAndLinkedReminders() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        let appointment = HealthRecord(
            familyID: familyID, memberID: child.id, type: .appointment,
            title: "Barnmottagning", startsAt: date, visibility: .sharedSummary
        )
        let ownerAppointment = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Eget besök", startsAt: date.addingTimeInterval(86_400)
        )
        let prescription = HealthPrescription(
            familyID: familyID, memberID: child.id, medicationName: "Läkemedel",
            renewalDueAt: date, renewalStatus: .due
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: child.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: date
        )
        let information = HealthProfileInformation(
            familyID: familyID, memberID: child.id, type: .allergy,
            title: "Allergi", details: "Privat uppgift"
        )
        let customReminder = HealthReminder(
            familyID: familyID, memberID: child.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: date
        )

        store.saveHealthRecord(appointment)
        store.saveHealthRecord(ownerAppointment)
        store.saveHealthPrescription(prescription)
        store.saveMedicationPickup(pickup)
        store.saveHealthProfileInformation(information)
        store.saveHealthReminder(customReminder)
        let childCalendarID = try XCTUnwrap(store.healthRecords.first(where: { $0.id == appointment.id })?.calendarItemID)
        let ownerCalendarID = try XCTUnwrap(store.healthRecords.first(where: { $0.id == ownerAppointment.id })?.calendarItemID)
        XCTAssertEqual(store.healthRecords.count, 2)
        XCTAssertEqual(store.healthPrescriptions.count, 1)
        XCTAssertEqual(store.medicationPickups.count, 1)
        XCTAssertEqual(store.healthProfileInformation.count, 1)
        XCTAssertEqual(store.healthReminders.count, 3)

        store.deleteMember(id: child.id)

        XCTAssertFalse(store.members.contains { $0.id == child.id })
        XCTAssertEqual(store.healthRecords.map(\.id), [ownerAppointment.id])
        XCTAssertTrue(store.healthPrescriptions.isEmpty)
        XCTAssertTrue(store.medicationPickups.isEmpty)
        XCTAssertTrue(store.healthProfileInformation.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertFalse(store.items.contains { $0.id == childCalendarID })
        XCTAssertTrue(store.items.contains { $0.id == ownerCalendarID })

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.healthRecords.map(\.id), [ownerAppointment.id])
        XCTAssertTrue(reloaded.healthPrescriptions.isEmpty)
        XCTAssertTrue(reloaded.medicationPickups.isEmpty)
        XCTAssertTrue(reloaded.healthProfileInformation.isEmpty)
        XCTAssertTrue(reloaded.healthReminders.isEmpty)
    }

    func testDeletingMemberRollsBackHealthDataAndRemindersWhenPersistenceFails() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        let childRecord = HealthRecord(
            familyID: familyID, memberID: child.id, type: .appointment,
            title: "Barnmottagning", startsAt: date
        )
        let ownerRecord = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Eget besök", startsAt: date.addingTimeInterval(86_400)
        )
        let prescription = HealthPrescription(
            familyID: familyID, memberID: child.id, medicationName: "Läkemedel G",
            renewalDueAt: date, renewalStatus: .due
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: child.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel G", dueAt: date
        )
        let customReminder = HealthReminder(
            familyID: familyID, memberID: child.id, targetType: .custom,
            title: "Egen påminnelse", firesAt: date
        )

        store.saveHealthRecord(childRecord)
        store.saveHealthRecord(ownerRecord)
        store.saveHealthPrescription(prescription)
        store.saveMedicationPickup(pickup)
        store.saveHealthReminder(customReminder)
        let beforeRecords = store.healthRecords
        let beforePrescriptions = store.healthPrescriptions
        let beforePickups = store.medicationPickups
        let beforeReminders = store.healthReminders
        let snapshotURL = directory.appendingPathComponent("snapshot.json")

        // Replace the snapshot file with a directory to force the next atomic write to fail.
        try FileManager.default.removeItem(at: snapshotURL)
        try FileManager.default.createDirectory(at: snapshotURL, withIntermediateDirectories: false)

        store.deleteMember(id: child.id)

        XCTAssertTrue(store.persistenceError != nil)
        XCTAssertTrue(store.members.contains { $0.id == child.id })
        XCTAssertEqual(store.healthRecords.map(\.id), beforeRecords.map(\.id))
        XCTAssertEqual(store.healthPrescriptions.map(\.id), beforePrescriptions.map(\.id))
        XCTAssertEqual(store.medicationPickups.map(\.id), beforePickups.map(\.id))
        XCTAssertEqual(store.healthReminders.map(\.id), beforeReminders.map(\.id))
        XCTAssertTrue(store.healthReminders.contains { $0.targetType == .prescriptionRenewal })
        XCTAssertTrue(store.healthReminders.contains { $0.targetType == .medicationPickup })
    }


    func testCancellingHealthVisitFromCalendarRemovesRecordReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date
        )
        store.saveHealthRecord(record)
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .record,
            targetID: record.id, title: "Vårdbesök", firesAt: date
        )
        store.saveHealthReminder(reminder)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        let item = try XCTUnwrap(store.items.first { $0.id == calendarID })

        store.saveCalendarItem(
            id: item.id, title: item.title, details: item.details, startsAt: item.startsAt,
            kind: .birthday, memberIDs: [member.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        XCTAssertEqual(store.healthRecords.first?.status, .cancelled)
        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertFalse(store.healthReminders.contains { $0.id == reminder.id })
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertFalse(reloaded.healthReminders.contains { $0.id == reminder.id })
    }

    func testDeletingCalendarVisitRemovesRecordReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date
        )
        store.saveHealthRecord(record)
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .record,
            targetID: record.id, title: "Vårdbesök", firesAt: date
        )
        store.saveHealthReminder(reminder)
        let item = try XCTUnwrap(store.items.first)

        store.deleteItem(item)

        XCTAssertEqual(store.healthRecords.first?.status, .cancelled)
        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertFalse(store.healthReminders.contains { $0.id == reminder.id })
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertFalse(reloaded.healthReminders.contains { $0.id == reminder.id })
    }

    func testCancelledHealthAppointmentRemovesLinkedCalendarItem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        store.saveHealthRecord(record)
        let linkedCalendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        XCTAssertTrue(store.items.contains { $0.id == linkedCalendarID })
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .record,
            targetID: record.id, title: "Vårdbesök", firesAt: record.startsAt
        )
        store.saveHealthReminder(reminder)
        XCTAssertTrue(store.healthReminders.contains { $0.id == reminder.id })

        var cancelled = try XCTUnwrap(store.healthRecords.first)
        cancelled.status = .cancelled
        store.saveHealthRecord(cancelled)

        XCTAssertEqual(store.healthRecords.count, 1)
        XCTAssertEqual(store.healthRecords.first?.status, .cancelled)
        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertFalse(store.items.contains { $0.id == linkedCalendarID })
        XCTAssertFalse(store.healthReminders.contains { $0.id == reminder.id })

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.healthRecords.first?.status, .cancelled)
        XCTAssertNil(reloaded.healthRecords.first?.calendarItemID)
        XCTAssertFalse(reloaded.items.contains { $0.id == linkedCalendarID })
        XCTAssertFalse(reloaded.healthReminders.contains { $0.id == reminder.id })
    }

    func testPrescriptionAndPickupUpdatesAndDeletesRollBackWhenPersistenceFails() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let renewalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let pickupDate = renewalDate.addingTimeInterval(86_400)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            renewalDueAt: renewalDate, renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: pickupDate
        )
        store.saveMedicationPickup(pickup)
        XCTAssertEqual(store.healthReminders.count, 2)

        // Keep the seeded snapshot intact while forcing all subsequent writes to fail.
        try FileManager.default.removeItem(at: directory)
        try Data("preserve".utf8).write(to: directory)

        var renewed = prescription
        renewed.renewalStatus = .renewed
        store.saveHealthPrescription(renewed)
        XCTAssertEqual(store.healthPrescriptions.first?.renewalStatus, .due)
        XCTAssertEqual(store.healthReminders.first {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
        }?.firesAt, renewalDate)

        var collected = pickup
        collected.status = .collected
        store.saveMedicationPickup(collected)
        XCTAssertEqual(store.medicationPickups.first?.status, .planned)
        XCTAssertEqual(store.healthReminders.first {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        }?.firesAt, pickupDate)

        store.deleteHealthPrescription(prescription.id)
        XCTAssertEqual(store.healthPrescriptions.map(\.id), [prescription.id])
        XCTAssertEqual(store.medicationPickups.first?.prescriptionID, prescription.id)
        XCTAssertTrue(store.healthReminders.contains {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
        })

        store.deleteMedicationPickup(pickup.id)
        XCTAssertEqual(store.medicationPickups.map(\.id), [pickup.id])
        XCTAssertTrue(store.healthReminders.contains {
            $0.targetType == .medicationPickup && $0.targetID == pickup.id
        })
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "preserve")
        XCTAssertNotNil(store.persistenceError)
    }

}
