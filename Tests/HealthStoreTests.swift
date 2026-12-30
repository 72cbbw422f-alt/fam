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

    func testDeletingHealthRecordPreservesCalendarItemStillLinkedToAnotherRecord() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let calendarID = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök A", startsAt: date, calendarItemID: calendarID
        )
        let second = HealthRecord(
            familyID: familyID, memberID: member.id, type: .followUp,
            title: "Uppföljning B", startsAt: date.addingTimeInterval(86_400),
            calendarItemID: calendarID
        )
        XCTAssertTrue(store.saveHealthRecord(first).isSuccess)
        XCTAssertTrue(store.saveHealthRecord(second).isSuccess)
        XCTAssertTrue(store.items.contains { $0.id == calendarID })

        XCTAssertTrue(store.deleteHealthRecord(first.id).isSuccess)

        XCTAssertEqual(store.healthRecords.map(\.id), [second.id])
        XCTAssertTrue(store.items.contains { $0.id == calendarID })
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.items.contains { $0.id == calendarID })
    }

    func testDeletingMemberPreservesCalendarItemLinkedToAnotherMembersHealthRecord() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let calendarID = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        let ownerRecord = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Ägarens besök", startsAt: date, calendarItemID: calendarID
        )
        let childRecord = HealthRecord(
            familyID: familyID, memberID: child.id, type: .followUp,
            title: "Barnets uppföljning", startsAt: date.addingTimeInterval(86_400),
            calendarItemID: calendarID
        )
        XCTAssertTrue(store.saveHealthRecord(ownerRecord).isSuccess)
        XCTAssertTrue(store.saveHealthRecord(childRecord).isSuccess)
        XCTAssertTrue(store.items.contains { $0.id == calendarID })

        store.deleteMember(id: child.id)

        XCTAssertEqual(store.healthRecords.map(\.id), [ownerRecord.id])
        XCTAssertTrue(store.items.contains { $0.id == calendarID })
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertNil(reloaded.persistenceError)
        XCTAssertEqual(reloaded.healthRecords.map(\.id), [ownerRecord.id])
        XCTAssertTrue(reloaded.items.contains { $0.id == calendarID })
    }

    func testCustomHealthReminderRejectsLinkedTargetID() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .custom,
            targetID: UUID(), title: "Egen påminnelse", firesAt: .now
        )

        let result = store.saveHealthReminder(reminder)

        XCTAssertFalse(result.isSuccess)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testLinkedHealthReminderRejectsDuplicateTargetWithDifferentID() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            renewalDueAt: .now, renewalStatus: .due
        )
        XCTAssertTrue(store.saveHealthPrescription(prescription).isSuccess)
        let duplicate = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .prescriptionRenewal,
            targetID: prescription.id, title: "Dublett", firesAt: .now
        )

        let result = store.saveHealthReminder(duplicate)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthReminders.filter {
            $0.targetType == .prescriptionRenewal && $0.targetID == prescription.id
        }.count, 1)
        XCTAssertNil(store.persistenceError)
    }

    func testPrescriptionCannotChangeMemberWhilePickupsReferenceIt() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: owner.id, medicationName: "Läkemedel",
            renewalDueAt: .now, renewalStatus: .due
        )
        XCTAssertTrue(store.saveHealthPrescription(prescription).isSuccess)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: owner.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: .now
        )
        XCTAssertTrue(store.saveMedicationPickup(pickup).isSuccess)

        var reassigned = prescription
        reassigned.memberID = child.id
        let result = store.saveHealthPrescription(reassigned)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthPrescriptions.first?.memberID, owner.id)
        XCTAssertEqual(store.medicationPickups.first?.prescriptionID, prescription.id)
        XCTAssertNil(store.persistenceError)
    }

    func testHealthRecordCannotOverwriteUnrelatedCalendarItemWithMatchingID() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let calendarID = UUID()
        let calendarResult = store.saveCalendarItem(
            id: calendarID, title: "Familjeaktivitet", details: nil, startsAt: date,
            kind: .other, memberIDs: [member.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        XCTAssertTrue(calendarResult.isSuccess)
        let originalItem = try XCTUnwrap(store.items.first(where: { $0.id == calendarID }))

        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: date, calendarItemID: calendarID
        )
        let result = store.saveHealthRecord(record)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.items.first(where: { $0.id == calendarID }), originalItem)
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testSnapshotRejectsOutOfRangeHealthRecordCoordinates() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            latitude: 61.7, longitude: 17.1
        )
        XCTAssertTrue(store.saveHealthRecord(record).isSuccess)

        let fileURL = directory.appendingPathComponent("snapshot.json")
        let data = try Data(contentsOf: fileURL)
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var records = try XCTUnwrap(snapshot["healthRecords"] as? [[String: Any]])
        records[0]["latitude"] = 120.0
        snapshot["healthRecords"] = records
        try JSONSerialization.data(withJSONObject: snapshot).write(to: fileURL)

        let reloaded = LocalFamilyStore(fileURL: fileURL)

        XCTAssertNotNil(reloaded.persistenceError)
        XCTAssertTrue(reloaded.healthRecords.isEmpty)
    }

    func testSnapshotRejectsDuplicateLinkedHealthReminderTargets() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            renewalDueAt: .now, renewalStatus: .due
        )
        XCTAssertTrue(store.saveHealthPrescription(prescription).isSuccess)

        let fileURL = directory.appendingPathComponent("snapshot.json")
        let data = try Data(contentsOf: fileURL)
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var reminders = try XCTUnwrap(snapshot["healthReminders"] as? [[String: Any]])
        var duplicate = try XCTUnwrap(reminders.first)
        duplicate["id"] = UUID().uuidString
        reminders.append(duplicate)
        snapshot["healthReminders"] = reminders
        try JSONSerialization.data(withJSONObject: snapshot).write(to: fileURL)

        let reloaded = LocalFamilyStore(fileURL: fileURL)

        XCTAssertNotNil(reloaded.persistenceError)
        XCTAssertTrue(reloaded.healthReminders.isEmpty)
    }

    func testReassigningHealthRecordKeepsLinkedReminderValid() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Cleo" }))
        let familyID = try XCTUnwrap(store.family?.id)
        var record = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .note,
            title: "Uppföljning", startsAt: .now
        )
        XCTAssertTrue(store.saveHealthRecord(record).isSuccess)
        let reminder = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .record,
            targetID: record.id, title: "Kontakta vården", firesAt: .now
        )
        XCTAssertTrue(store.saveHealthReminder(reminder).isSuccess)

        record.memberID = child.id
        record.visibility = .sharedSummary
        let result = store.saveHealthRecord(record)

        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(store.healthReminders.first?.memberID, child.id)
        XCTAssertEqual(store.healthReminders.first?.visibility, .sharedSummary)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertNil(reloaded.persistenceError)
        XCTAssertEqual(reloaded.healthReminders.first?.memberID, child.id)
    }


    func testHealthStoreRejectsNonFiniteDatesBeforePersistence() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let invalidDate = Date(timeIntervalSince1970: .nan)
        let infiniteDate = Date(timeIntervalSince1970: .infinity)

        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .note,
            title: "Ogiltig journalpost", startsAt: invalidDate
        )
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel",
            prescriptionValidUntil: infiniteDate
        )
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id,
            medicationName: "Läkemedel", dueAt: invalidDate
        )
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .custom,
            title: "Ogiltig påminnelse", firesAt: invalidDate
        )

        XCTAssertFalse(store.saveHealthRecord(record).isSuccess)
        XCTAssertFalse(store.saveHealthPrescription(prescription).isSuccess)
        XCTAssertFalse(store.saveMedicationPickup(pickup).isSuccess)
        XCTAssertFalse(store.saveHealthReminder(reminder).isSuccess)
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.healthPrescriptions.isEmpty)
        XCTAssertTrue(store.medicationPickups.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertNil(store.persistenceError)
    }


    func testFailedHealthRecordSaveRollsBackRecordCalendarItemAndReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let owner = try XCTUnwrap(store.members.first)
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let familyID = try XCTUnwrap(store.family?.id)
        let initialDate = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: owner.id, type: .appointment,
            title: "Ursprunglig tid", startsAt: initialDate, visibility: .private
        )
        XCTAssertTrue(store.saveHealthRecord(record).isSuccess)
        let savedRecord = try XCTUnwrap(store.healthRecords.first)
        let reminder = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .record,
            targetID: savedRecord.id, title: "Besök", firesAt: initialDate
        )
        XCTAssertTrue(store.saveHealthReminder(reminder).isSuccess)
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        var changed = savedRecord
        changed.memberID = child.id
        changed.title = "Ändrad tid"
        changed.startsAt = initialDate.addingTimeInterval(86_400)
        changed.visibility = .sharedSummary
        let result = store.saveHealthRecord(changed)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedPrescriptionSaveRollsBackPrescriptionAndRenewalReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel A",
            remainingRepeats: 2, renewalDueAt: date, renewalStatus: .due
        )
        XCTAssertTrue(store.saveHealthPrescription(prescription).isSuccess)
        let previousPrescriptions = store.healthPrescriptions
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        var changed = try XCTUnwrap(store.healthPrescriptions.first)
        changed.medicationName = "Läkemedel B"
        changed.remainingRepeats = 1
        changed.renewalStatus = .requested
        changed.renewalDueAt = date.addingTimeInterval(86_400)
        let result = store.saveHealthPrescription(changed)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthPrescriptions, previousPrescriptions)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedMedicationPickupSaveRollsBackPickupAndReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: nil,
            medicationName: "Läkemedel A", dueAt: date, status: .planned
        )
        XCTAssertTrue(store.saveMedicationPickup(pickup).isSuccess)
        let previousPickups = store.medicationPickups
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        var changed = try XCTUnwrap(store.medicationPickups.first)
        changed.medicationName = "Läkemedel B"
        changed.dueAt = date.addingTimeInterval(86_400)
        changed.status = .completed
        let result = store.saveMedicationPickup(changed)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.medicationPickups, previousPickups)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedPrescriptionDeletionRollsBackPrescriptionPickupLinkAndReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let prescription = HealthPrescription(
            familyID: familyID, memberID: member.id, medicationName: "Läkemedel A",
            remainingRepeats: 2, renewalDueAt: date, renewalStatus: .due
        )
        XCTAssertTrue(store.saveHealthPrescription(prescription).isSuccess)
        let savedPrescription = try XCTUnwrap(store.healthPrescriptions.first)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: savedPrescription.id,
            medicationName: "Läkemedel A", dueAt: date
        )
        XCTAssertTrue(store.saveMedicationPickup(pickup).isSuccess)
        let previousPrescriptions = store.healthPrescriptions
        let previousPickups = store.medicationPickups
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        let result = store.deleteHealthPrescription(savedPrescription.id)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthPrescriptions, previousPrescriptions)
        XCTAssertEqual(store.medicationPickups, previousPickups)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedMedicationPickupDeletionRollsBackPickupAndReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let pickup = MedicationPickup(
            familyID: familyID, memberID: member.id, prescriptionID: nil,
            medicationName: "Läkemedel A",
            dueAt: Date(timeIntervalSince1970: 1_800_000_000), status: .planned
        )
        XCTAssertTrue(store.saveMedicationPickup(pickup).isSuccess)
        let savedPickup = try XCTUnwrap(store.medicationPickups.first)
        let previousPickups = store.medicationPickups
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        let result = store.deleteMedicationPickup(savedPickup.id)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.medicationPickups, previousPickups)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedHealthRecordDeletionRollsBackRecordCalendarItemAndReminder() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Besök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertTrue(store.saveHealthRecord(record).isSuccess)
        let savedRecord = try XCTUnwrap(store.healthRecords.first)
        let reminder = HealthReminder(
            familyID: familyID, memberID: member.id, targetType: .record,
            targetID: savedRecord.id, title: "Besök",
            firesAt: savedRecord.startsAt.addingTimeInterval(-3_600)
        )
        XCTAssertTrue(store.saveHealthReminder(reminder).isSuccess)
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        let result = store.deleteHealthRecord(savedRecord.id)

        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedMemberDeletionRollsBackMemberAndAllHealthLinks() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: child.id, type: .appointment,
            title: "Besök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertTrue(store.saveHealthRecord(record).isSuccess)
        let savedRecord = try XCTUnwrap(store.healthRecords.first)
        let reminder = HealthReminder(
            familyID: familyID, memberID: child.id, targetType: .record,
            targetID: savedRecord.id, title: "Besök",
            firesAt: savedRecord.startsAt.addingTimeInterval(-3_600)
        )
        XCTAssertTrue(store.saveHealthReminder(reminder).isSuccess)
        let previousMembers = store.members
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousReminders = store.healthReminders

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("block persistence".utf8).write(to: snapshotURL)

        store.deleteMember(id: child.id)

        XCTAssertEqual(store.members, previousMembers)
        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.healthReminders, previousReminders)
        XCTAssertNotNil(store.persistenceError)
    }
}
