# Vogyr driver eligibility

## Product rule

Driver privileges are limited to adults aged 18 or older. Student membership is rider-only. Adding vehicle details never grants driving privileges.

Driver access requires:
1. A date of birth establishing age 18 or older.
2. Administrator verification of the date of birth against a valid driving licence.
3. Administrator approval of licence, insurance, and vehicle information.
4. Explicit administrator assignment of the driver role.

The date of birth is stored in the RLS-protected `driver_verifications` table. A self-reported date is not proof of age. The administrator must inspect the underlying documentation. Any user update to verification details resets verification to pending.

## Production transition

Migration 015 demoted existing unverified driver profiles and cancelled active rides posted by those accounts. At the time of migration, there were no pending or accepted ride requests on the affected active ride. Affected users must complete verification and receive administrator approval before driver access can be restored.

## Legal and operational requirements

The 18+ rule is a Vogyr product policy, not a determination of legal driving eligibility. Operators must independently confirm:
- The licence is valid for the vehicle and jurisdiction.
- Graduated-licensing, passenger, supervision, and time-of-day restrictions are satisfied.
- Insurance expressly permits the proposed use and passengers.
- Applicable safeguarding and background-check requirements are satisfied.
- Required guardian and academy approvals are obtained.

For Washington operations, confirm current requirements with the Washington State Department of Licensing, the insurer, and qualified legal counsel. Software checks do not replace legal or insurance review.
