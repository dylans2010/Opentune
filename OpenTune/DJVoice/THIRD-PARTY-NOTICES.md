# DJ Voice — Third-Party Notices

Scope: the DJ Voice feature in Listenify (on-device neural DJ voice).
Written: 2026-12-03. This file is developer documentation, not user-facing UI:
it may — and should — name the model and its upstream projects. User-facing
strings must never name the model (Dylan's decision, 2026-12-03).

> **Reconciliation note (2026-12-03, coordinator):** this is the single
> canonical notices file, merged from the slice-E file
> (`OpenTune/DJVoice/THIRD-PARTY-NOTICES.md`, 360 lines) and the independent
> licensing slice (`DJVoice/THIRD_PARTY_NOTICES.md`, repo root, deleted).
> Where the two disagreed, this file governs: **MLX Swift is MIT**
> (Copyright (c) 2023 ml-explore), not Apache-2.0 as the slice-E file
> stated — verified live 2026-12-03. Nothing in §§1–4 is bundled yet;
> see §0.

**Merge status (2026-12-03):** this merged file now *is*
`OpenTune/DJVoice/THIRD-PARTY-NOTICES.md` — the slice-E copy at that path was
replaced by this canonical file, so there is exactly one notices file. The
repo-root duplicate (`DJVoice/THIRD_PARTY_NOTICES.md`) is deleted. The verified
position on the one disagreement is MLX Swift **MIT**, not Apache-2.0 (§5).

---

## 0. What is actually integrated as of 2026-12-03 — read from the code

- Declared v1 inference route: **Core ML**. `DJVoiceTypes.swift`
  (`OpenTune/OpenTuneCore/Sources/OpenTuneCore/DJVoice/DJVoiceTypes.swift`)
  states "the neural engine is the CoreML route" and "v1 synthesis uses
  `kokoroCoreML`". The `kokoroMLX` engine kind is retained for the profile
  default and for a future MLX engine.
- **No engine implementation exists yet.** There is no `DJVoiceEngine`
  conformance, no Core ML model file (`.mlpackage`/`.mlmodelc`), and no
  inference code anywhere in the repo. `DJVoiceTypes.swift` defines only the
  `DJVoiceEngine` protocol and the request/cache-key types.
- **No third-party inference or G2P package is linked.** `Package.swift`
  declares one third-party dependency, ZIPFoundation 0.9.21 (MIT, not a DJ
  Voice dependency). `project.yml` contains no Kokoro/MLX/Misaki reference.
  There is no G2P/phonemization code in the DJVoice sources.
- **No model download is wired yet.** The catalog
  (`DJVoiceCatalog.swift`) treats the voice model as an optional on-demand
  download (voices start at `.requiresModelDownload`); the download slice
  (slice D) had not landed when this file was written.
- The file `KOKORO-RESEARCH.md`, cited in the `DJVoiceTypes.swift` header
  comment as the source for the CoreML route decision, **does not exist in
  the repository** as of 2026-12-03. The route is therefore recorded here as
  declared-in-code, with its research basis unverified.
- Consequence for this file: **nothing in §§1–4 is bundled yet.** §1 is the
  asset the feature is designed to download on demand; §§2–4 are candidate
  routes, each clearly labeled, and only the route slice A actually lands
  may stay in the shipped notices. At packaging time, delete the sections
  for routes that were not used and record the exact source, version/commit,
  and checksum of whatever was used.

Verification status (all checks done live on 2026-12-03):

- Kokoro-82M weights + voice packs licence: **VERIFIED** — Apache-2.0
  (Hugging Face model card, fetched directly; `hexgrad/kokoro` repo,
  GitHub licence metadata Apache-2.0, LICENSE file present).
- `hexgrad/kokoro` inference library licence: **VERIFIED** — Apache-2.0
  (same repo metadata). Listenify does not use this Python library.
- kokoro-ios licence: **VERIFIED** — MIT (GitHub licence metadata for
  `mlalma/kokoro-ios`; copyright holder Lassi Maksimainen, 2025).
- Misaki / MisakiSwift licence: **VERIFIED** — Apache-2.0 (GitHub licence
  metadata for `mlalma/MisakiSwift`; upstream `hexgrad/misaki` Apache-2.0).
- MLX Swift licence: **VERIFIED** — MIT, Copyright (c) 2023 ml-explore
  (GitHub licence metadata for `ml-explore/mlx-swift`, corroborated by
  independent third-party-notices files). This corrects the slice-E file,
  which states Apache-2.0 for MLX Swift.
- espeak-ng licence: **VERIFIED** — GPL-3.0-or-later (GitHub licence
  metadata for `espeak-ng/espeak-ng`; project README: "released under the
  GPL version 3 or later license").
- Core ML conversion source for the declared v1 route: **UNVERIFIED** — no
  conversion, commit, or source repository is named anywhere in the repo.
  Candidate conversions and their licences are listed in §1.3, labeled
  as candidates, not as bundled components.
- Multilingual G2P for the full 54-voice catalog: **UNVERIFIED** — no
  choice has landed; see §3.
- Whether kokoro-ios / MisakiSwift / MLX Swift are actually linked into
  the app: **PENDING** — none is linked as of this writing.
- kokoro-ios MIT licence text: the standard MIT text with the copyright
  line in §6 is reproduced from the upstream LICENSE file as quoted by
  independent sources (GitHub API licence metadata + project documentation
  quoting the LICENSE file). The raw LICENSE file was not fetched directly
  in this slice; re-confirm it verbatim against the pinned commit at
  packaging time.

---

## 1. Kokoro-82M model weights and voice packs — Apache License 2.0

- Project: Kokoro-82M, an 82M-parameter text-to-speech model.
- Author / licensor: hexgrad.
- Source: https://huggingface.co/hexgrad/Kokoro-82M
- Code repository: https://github.com/hexgrad/kokoro
- Licence: **Apache License 2.0**. The model card states the weights are
  Apache-licensed and deployable "anywhere from production environments to
  personal projects"; its Licenses section lists "Apache 2.0 weights in this
  repository". The `hexgrad/kokoro` repository is licensed Apache-2.0.
- Version used: v1.0, published 2025-01-27 — 8 languages, 54 voices,
  model SHA256 `496dba118d1a58f5f3db2efc88dbdc216e0483fc89fe6e47ee1f2c53f18ad1e4`
  (as stated on the model card). Record the checksum of the artifact actually
  downloaded at packaging time; if a different version or a converted
  artifact ships, update this section.
- What Listenify uses: the model weights and the 54 v1.0 voice packs, fetched
  from `hexgrad/Kokoro-82M` (the `voices/` listing in that repository).
  Voice packs ship under the same Apache-2.0 weights licence as the model.
  No weights are compiled into the app binary: the model is an **optional
  on-demand download** (Dylan's decision, 2026-12-03) and DJ works without it.
- Required attribution (Apache-2.0 §4): a copy of the Apache License 2.0 is
  reproduced in full in §7 of this file, and this notice identifies the work
  and its licensor. No modifications are made to the weights by Listenify. If
  a converted artifact (quantisation, ONNX export, Core ML export) is
  shipped instead of the upstream weights, this section must be updated to
  name the conversion, its source, and its licence — a conversion does not
  erase the upstream Apache-2.0 terms on the weights.
- Training data: the model card states Kokoro was trained exclusively on
  permissive/non-copyrighted audio data and IPA phoneme labels, and lists
  two CC BY training-data attributions (Koniwa `tnc`, CC BY 3.0; SIWIS,
  CC BY 4.0). Those are training data, not assets distributed with the app;
  no separate attribution for them is owed in the app, and they are recorded
  here only so the provenance is not lost.
- Architecture credit (not a licence obligation): StyleTTS 2, by
  https://github.com/yl4579/StyleTTS2. The model card's Licenses section
  also notes MIT inference code in the Kokoro-TTS demo space adapted from
  StyleTTS2; Listenify does not use that code.

### 1.3 Core ML conversion — CANDIDATE, not bundled, source unverified

The declared v1 route is Core ML, but no conversion is named in the repo.
Do not ship a converted model without first recording its source here.
Two conversions found live on 2026-12-03, for slice A to choose between
(or to replace with another verified source):

- **FluidInference/kokoro-82m-coreml** — MIT. Core ML conversion of
  hexgrad/Kokoro-82M in a 7-stage chain for the Apple Neural Engine,
  originally by @laishere (MIT, Lai Yongkang 2025), repackaged by
  FluidInference (MIT). Model weights remain hexgrad/Kokoro-82M
  (Apache-2.0). Source: https://huggingface.co/FluidInference/kokoro-82m-coreml
- **mattmireles/kokoro-coreml** — Apache-2.0, inherited from Kokoro-82M;
  its G2P assets are Apache-2.0 from FluidInference/kokoro-82m-coreml.
  Source: https://huggingface.co/mattmireles/kokoro-coreml and
  https://github.com/mattmireles/kokoro-coreml

Whichever conversion ships, its own licence text (MIT, if the laishere /
FluidInference conversion is used) must be added to §6 with its exact
copyright line before release.

---

## 2. kokoro-ios — MIT License — CANDIDATE (MLX route), NOT bundled

- Project: Kokoro TTS for iOS and macOS (MLX Swift port of Kokoro).
- Author / copyright holder: Lassi Maksimainen, 2025. Upstream repository
  `mlalma/kokoro-ios`, https://github.com/mlalma/kokoro-ios.
  `nonstrict-hq/kokoro-ios` is a fork of the upstream; use the upstream
  repository as the canonical source.
- Licence: **MIT License**. Full text in §6.
- Status: **NOT bundled.** This is the candidate implementation for the
  MLX route (`kokoroMLX` engine kind), which is retained in code for a
  future engine but is not the v1 route. Include this section in the
  shipped notices only if slice A links kokoro-ios.
- Warning — verify before bundling: project documentation for kokoro-ios
  states that an eSpeak NG port for iOS/macOS is included in that
  repository. eSpeak NG is GPL-3.0-or-later (see §4). If the kokoro-ios
  tree as pinned actually contains GPL-licensed eSpeak NG code, bundling
  kokoro-ios would bring the GPL consequence in §4 with it. This was
  verified only from project documentation, not from the kokoro-ios tree
  itself — whoever pins kokoro-ios must inspect the pinned tree and
  resolve this in writing before it ships.

---

## 3. Misaki and MisakiSwift — Apache License 2.0 — CANDIDATE (G2P), NOT bundled

- Misaki (upstream G2P library): hexgrad,
  https://github.com/hexgrad/misaki, Apache License 2.0. The reference
  Kokoro stack uses Misaki for grapheme-to-phoneme conversion.
- MisakiSwift (Swift port of Misaki): mlalma,
  https://github.com/mlalma/MisakiSwift, Apache License 2.0
  (`nonstrict-hq/MisakiSwift` is a fork of the same upstream).
- Licence: **Apache License 2.0**, full text in §7.
- Status: **NOT bundled.** Candidate G2P for the MLX route only.
- Limitation: **MisakiSwift covers English G2P only.** The full
  multilingual catalog (Dylan's decision, 2026-12-03: 54 voices across
  en-US, en-GB, Spanish, French, Hindi, Italian, Japanese, Brazilian
  Portuguese, Mandarin Chinese) needs a G2P for the non-English languages,
  and no such choice has landed. Whatever is chosen must be added here with
  its licence before it ships. The reference stack's answer for those
  languages is espeak-ng — see §4; do not adopt it silently.

---

## 4. espeak-ng — GPL-3.0-or-later — NOT BUNDLED, EXCLUDED FROM v1

- Project: eSpeak NG, open-source speech synthesiser.
- Source: https://github.com/espeak-ng/espeak-ng
- Licence: **GNU General Public License v3.0 or later (GPL-3.0-or-later)**.
  GitHub licence metadata: GPL-3.0; project README: "released under the
  GPL version 3 or later license".
- Status: **NOT bundled, NOT linked, NOT a dependency of any kind in v1.**
- Why it matters: the reference Kokoro Python stack installs espeak-ng
  for English out-of-dictionary fallback and for some non-English
  languages, and the model card lists a "GPLv3 dependency in espeak-ng".
  Listenify must not inherit that dependency by accident — through
  kokoro-ios (§2), through a G2P choice (§3), or through a vendored C
  library.
- Consequence, in brief: GPL-3.0-or-later is strong copyleft. Linking
  espeak-ng code into the Listenify app would make the combined app a
  covered work, and distributing it would require the app's corresponding
  source to be made available under GPL-3.0-or-later. Do NOT add espeak-ng
  (or any GPL-licensed component) to the app without Dylan's explicit
  decision after seeing this consequence in writing. If a later slice
  concludes espeak-ng is the only viable multilingual G2P, the launch
  must stop until that decision is made.

---

## 5. MLX Swift (and MLX) — MIT License — CANDIDATE (transitive, MLX route), NOT bundled

- Project: MLX Swift, the Swift API for Apple's MLX framework.
- Author: ml-explore (Apple).
- Source: https://github.com/ml-explore/mlx-swift
- Licence: **MIT License**, Copyright (c) 2023 ml-explore. Full text in §6.
- Status: **NOT bundled.** Transitive dependency of kokoro-ios (§2) only;
  it enters the app only if the MLX route is used.
- **Correction:** the slice-E notices file states MLX Swift is
  Apache-2.0. That is wrong. GitHub licence metadata for
  `ml-explore/mlx-swift` is MIT, and independent third-party-notices
  files for other apps list mlx-swift (and the underlying `mlx` library,
  Copyright © 2023 Apple Inc.) as MIT. The slice-E file must be corrected
  when the two files are reconciled. The Apache-2.0 full text in §7 does
  NOT apply to MLX Swift.

---

## 6. MIT License (full text)

Applies to: kokoro-ios (§2, Copyright (c) 2025 Lassi Maksimainen) and MLX
Swift / MLX (§5, Copyright (c) 2023 ml-explore; MLX Copyright © 2023 Apple
Inc.). Each copyright line above is the notice for its own component; the
licence terms below are the same for both.

```
MIT License

Copyright (c) 2025 Lassi Maksimainen
Copyright (c) 2023 ml-explore
Copyright © 2023 Apple Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## 7. Apache License, Version 2.0 (full text)

Applies to: Kokoro-82M weights and voice packs (§1), Misaki and
MisakiSwift (§3). Text is the canonical Apache License 2.0 from
https://www.apache.org/licenses/LICENSE-2.0.txt.

```
                                 Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright [yyyy] [name of copyright owner]

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

---

## 8. Not covered here (no notice needed)

- **Apple system frameworks** — `AVSpeechSynthesizer` (the DJ Voice
  fallback), Core ML, AVFoundation, NaturalLanguage. Part of the OS, not
  bundled components; no third-party notice is owed for them.
- **ZIPFoundation 0.9.21 (MIT)** — already a dependency of OpenTuneCore
  (`Package.swift`); not a DJ Voice dependency, so its notice is not
  duplicated here. No repo-wide notices file for it existed as of
  2026-12-03; if one is created later, point at it from here.

---

## 9. Open items — resolve before shipping

1. ~~Reconcile this file with `OpenTune/DJVoice/THIRD-PARTY-NOTICES.md`
   (slice E) into one canonical file; correct the MLX Swift licence
   there (MIT, §5, not Apache-2.0).~~ DONE 2026-12-03 — this file *is*
   the merged canonical copy; the repo-root duplicate was deleted.
2. **OPEN — Core ML conversion not chosen, nothing bundled.** No
   conversion source, commit or licence is named anywhere in the repo, so
   §1.3 lists candidates only; no converted artifact ships yet. The
   model artifact's exact source and checksum (§1) must be recorded when
   the download route actually lands. `KOKORO-RESEARCH.md`, cited in the
   `DJVoiceTypes.swift` header, **is absent from the repository** — the
   route's research basis is not written down there. Neither this file
   nor the code may claim it exists until it is added.
3. **OPEN — multilingual G2P undecided.** No G2P for the non-English
   voices has been chosen or licensed (§3). espeak-ng (§4, GPL-3.0-or-
   later) is NOT bundled and must not enter through a dependency.
4. **OPEN — packaging confirmation pending.** Nothing in §§2, 3, 5 is
   linked as of 2026-12-03 (`Package.swift` has no such dependency), so
   none of those sections may be described as bundled. At packaging time,
   confirm what is actually linked, delete the sections for routes not
   used, and if kokoro-ios is ever pinned, inspect its tree for the
   eSpeak NG port (§2 warning) first.
5. **OPEN — MIT text re-confirmation pending.** The §6 kokoro-ios text
   has not been re-read verbatim against the pinned commit's LICENSE
   file; re-confirm it before that component ships.
