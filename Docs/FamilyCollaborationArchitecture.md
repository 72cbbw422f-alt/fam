# Family collaboration architecture

## Product contract

A family is a shared workspace, not a device-local account. A person may use more than one device, and a family profile may exist without a linked person/account (for example, a child profile).

## Provider boundary

- Keep feature views and domain operations behind `FamilyRepository`.
- Keep `LocalFamilyStore` as the offline/local implementation and recovery source.
- Add a CloudKit-backed repository only after the Apple Developer team, iCloud container, CloudKit capability, and production schema are configured.
- Do not silently switch a local family to a cloud family. Migration must be explicit, backed up, validated, and resumable.

## Identity and invitations

- `FamilyMember` is a family profile; it is not an authentication account.
- `AdultMembershipLink` maps an adult profile to a verified, opaque CloudKit participant identity. `AdultMembershipLinkPolicy` must validate the exact family and member IDs, reject child-profile links, and prevent duplicate active participant associations. Never use email as the CloudKit identity key.
- `FamilyInvitation` stores invitation lifecycle metadata only. CloudKit `CKShare` is responsible for issuing, delivering, and validating the actual share invitation. Never invent a locally trusted invite URL or bearer token.
- The owner can invite and remove participants and transfer ownership. Member roles must be enforced by repository operations, not only by hiding UI controls.
- A linked adult account may use multiple devices. Device identity must not be used as membership identity.

## Health information

- Being a participant in a family share does not automatically grant access to every member's health data.
- `FamilyHealthAccessGrant` is an explicit, revocable grant scoped to one subject profile and one recipient profile in one family. `FamilyHealthAccessPolicy` validates family scope, adult recipient status, and who may grant access for adult versus child profiles.
- Before enabling cloud sharing, define and test guardian/child consent rules and ensure health records, prescriptions, pickups, profile information, and reminders follow the same access policy.
- CloudKit record sharing is not a substitute for application-level authorization. Validate authorization at every read/write boundary.

## Synchronization and conflict handling

- Use stable record IDs and explicit modification metadata.
- Treat CloudKit notifications as hints to fetch changes, not as the only source of truth.
- Queue local writes while offline and retry idempotently.
- Define conflict rules per data type. Never use last-write-wins for destructive operations without a recovery path.
- Preserve recurrence exception/override relationships and health-record/calendar links during sync.
- A participant leaving a share must not delete the owner's canonical data.

## Migration and release gates

1. Configure and test the iCloud container and CloudKit schema in a development environment.
2. Implement account availability and CKShare creation/acceptance/revocation.
3. Add repository-backed membership and permission operations.
4. Implement record-by-record sync with offline queueing and conflict tests.
5. Extend recovery archives and migration audits to include collaboration metadata and consent grants.
6. Migrate a copy of local data, validate record counts and relationships, and prove rollback.
7. Test owner, adult participant, child profile, multiple devices for one account, offline edits, revoked participants, and health-data denial.
8. Only then enable CloudKit for real users and consider IPA/App Store packaging.

## Current implementation boundary

The collaboration domain types, validation policies, and local lifecycle operations are implemented behind `FamilyRepository`; `LocalFamilyStore` persists invitation metadata, adult membership links, and health access grants. Recovery archives and the migration audit include these collections, while older archives and local snapshots without the optional collaboration fields remain readable. Expired pending invitations are blocked from migration.

This is still local groundwork, not a working CloudKit collaboration service. There is no CloudKit-backed repository, CKShare invitation flow, account authentication/linking UI, cloud sync queue, or two-device conflict handling yet. Do not present multi-device synchronization or invitations as available until the release gates above pass. Health grants are application policy scaffolding, not proof of legal guardian consent or complete health-data authorization.
