# The archive's signing key

The image's apt source is `signed-by=/usr/share/keyrings/moalgebry-archive-keyring.gpg`,
so every index the archive publishes has to be signed by a key in that keyring. An
unsigned index is an archive every installed machine refuses.

This page says which keys the keyring holds, where the private half lives, and what to
do when it is lost. It never contains the private key, any part of it, or the
passphrase: this repository is public, and a private key published here would let
anyone sign a package that every installed machine trusts.

## What the keyring holds

`archive/moalgebry-archive-keyring.gpg` carries two keys, and both are trusted:

| Fingerprint | UID | State |
| --- | --- | --- |
| `54D2AD70A08E949F5BFEA141E6638D9F5EC19137` | Moalgebry Archive (package signing) &lt;archive@moalgebry.invalid&gt; | retired: private half lost on 26 December 2026 |
| `FB2918D4786CAD7EE817CCE625F9606F11BD31A8` | Moalgebry Archive (package signing) &lt;archive@moalgebry.invalid&gt; | current, RSA-4096, no expiry, created 27 December 2026 |

The old key stays in the keyring on purpose. An index signed before the rotation
verifies with it, and a machine installed from an older image keeps working while it
catches up. `archive/public.asc` carries both public keys as well, for anyone who
fetches the key by hand.

## Where the private half lives

As two GitHub Actions secrets on this repository, and nowhere else:

- `APT_SIGNING_KEY`: the passphrase-protected private key, armored.
- `APT_SIGNING_KEY_PASSPHRASE`: the passphrase that unlocks it.

`ci/build-repo.sh` imports the key from the first secret into a throwaway `GNUPGHOME`
and signs with it; `ci/publish-repo.sh` runs that. Nothing in the tree, no artifact and
no branch holds the private half.

## Rotation, when the private half is lost again

1. Generate a new key on a machine you trust: RSA-4096, sign-only, no expiry, the same
   UID as above, protected by a passphrase.
2. `gpg --armor --export-secret-keys <fingerprint>` and store the output as
   `APT_SIGNING_KEY`; store the passphrase as `APT_SIGNING_KEY_PASSPHRASE`.
3. Add the new public key to the shipped keyring and to `archive/public.asc`:
   `gpg --no-default-keyring --keyring archive/moalgebry-archive-keyring.gpg --import new.asc`
   and append `gpg --armor --export <fingerprint>` to `archive/public.asc`. Keep the old
   key in both, and add a row to the table above.
4. Run the publish workflow. Its last step verifies the new `InRelease` against the
   shipped keyring, so a key that was not added to the keyring fails the job instead of
   publishing an index nobody can verify.

No rotation can be done without the private key being written down somewhere. Keeping
it only in a CI secret means it cannot be lost with a laptop, and means a copy of this
repository is not a copy of the signing power.
