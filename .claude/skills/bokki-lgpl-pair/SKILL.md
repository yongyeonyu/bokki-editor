---
name: bokki-lgpl-pair
description: Make the LGPL 2.1 §6 source and relink pair for a BOKKI Editor build that is going to review. Use after the owner decides which build is submitted.
---

# LGPL pair for build N

The full text is `Vendor/OpenSourceCompliance/bokki/README.md`. Summary of what goes wrong:

- Make the pair **per build**, from the **commit that build was made from** (STATUS builds table), in a **clean worktree
  on the Mac disk**, beside `../finalier-kit` and `../bokki-encoder-kit`. exFAT came out 16 bytes off and the script
  refused it; a dirty tree packages files the build did not have.
- Needs the owner's word only for the site step; making the files is local.

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
git worktree add ../bokki-lgpl-N <commit>
cd ../bokki-lgpl-N
Vendor/OpenSourceCompliance/bokki/prepare_source_bundle.sh --marketing-version 1.0 --build-version N
Vendor/OpenSourceCompliance/bokki/prepare_relink_materials.sh --marketing-version 1.0 --build-version N
```

1. Success means `relinkedBinaryMatchesBuild=true` (UUID-normalised) and zero `/Users/` left in the link command.
2. Copy the two `.tar.xz` to `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/` (not committed; the Mac disk stays clean), `git worktree remove` the worktree.
3. Record sizes, object count and SHA-256 in `docs/TESTING.md` ("LGPL §6 자료, 빌드 N"); tick `test.md` 2-1.
4. Listing the hashes on the site's open-source page (`~/Documents/bokkiyaw-site`) and deploying: owner's word first;
   never rewrite that repo's history.
