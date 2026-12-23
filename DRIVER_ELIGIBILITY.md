# Vogyr driver eligibility

Student membership is rider-only. Driver access requires an account holder to be at least 18, an administrator to verify the date of birth against a valid licence and approve licence/insurance/vehicle details, and an administrator to explicitly grant the driver role. Adding a vehicle never grants driving privileges.

The date of birth is stored only in the RLS-protected `driver_verifications` record. A self-reported date is not proof of age; administrators must check source documents. Any subsequent self-update resets verification to pending under the existing verification trigger.

Migration 010 depends on migration 009. It deliberately fails closed for existing driver accounts: active rides are cancelled, existing driver verification is reset, and the driver role is changed to rider. Review and communicate this impact before applying migration 010 in production.

The 18+ product rule is not a legal determination. Operators must independently verify jurisdiction-appropriate licence class and validity, graduated-licensing/passenger restrictions, insurer permission and coverage, safeguarding/background-check obligations, and applicable guardian/academy consent. For Washington operations, obtain current advice from the Washington State Department of Licensing, the insurer, and qualified legal counsel. Software checks do not replace these requirements.
