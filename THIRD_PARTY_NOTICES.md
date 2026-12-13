# Third-Party Notices

Grateful Day iOS is an independent project owned by Seth Sager and licensed under the MIT License, Copyright (c) 2026 Seth Sager (see [LICENSE](LICENSE)). It is not a fork or derivative of Wisp or Zap Cooking, and that license covers original Grateful Day iOS code.

The components below are used in Grateful Day iOS but are not owned by Seth Sager. Each keeps its own copyright and license, reproduced here as those licenses require. Their notices cover only the files listed in each section, not the rest of Grateful Day iOS.

## 1. Wisp iOS: five cryptography and encoding files

- **Source:** [barrydeen/wisp-ios](https://github.com/barrydeen/wisp-ios), `main` at commit `914febaf597fc044a680ead632931009b21d641a` (fetched 2026-11-21).
- **Author:** Barry Deen. Git history shows these five files were written and committed by Barry Deen alone.
- **License:** MIT, as stated in the upstream README §License, which reproduces the full license text below. The upstream repository has no separate LICENSE file; Barry Deen's Android sibling project [barrydeen/wisp](https://github.com/barrydeen/wisp) carries the same MIT license as a LICENSE file.
- **Scope of the grant:** the README's MIT statement was added in upstream commit `06b99cd` ("init wisp-ios"), the same commit that introduced all five files, and the README has had no other commit since. Every upstream revision of the five files (`06b99cd`, `ab25bcd`, and for `Bech32.swift` also `f007f61`) was made by Barry Deen while that statement was in place.
- **What this notice covers:** only the five files in the table. Barry Deen's copyright and this license apply to those files, not to Grateful Day iOS as a whole. No other Wisp or Zap Cooking code is used, and none may be added without separate authorization.
- **Status:** included in `Sources/NostrCore/Wisp/`, copied verbatim from the upstream blobs listed below. Each file starts with a header naming its source path, the upstream commit and blob, and Barry Deen's copyright line. Everything after the header is unmodified (the file body hashes to the blob in the table), except where a dated "Modified for Grateful Day" note marks a change.
- **Modified:** `Schnorr.swift`, 2026-12-08 (P357). `sign` and `randomPrivkey` now draw their random bytes through Grateful Day's `SecureRandom`, which checks the `SecRandomCopyBytes` status and throws on failure. Signatures are unchanged. Its body no longer hashes to the blob below; the blob records the version that was copied.

| File | Upstream path | Upstream blob (git) | Lines |
|---|---|---|---|
| `Nip44.swift` | `/Nip44.swift` | `b3dc593b30fb64079ac3d7c6da38426fd9027a90` | 136 |
| `ChaCha20.swift` | `/ChaCha20.swift` | `5ce10e0c0b8ff9d923de22fad598a06049557f02` | 101 |
| `Schnorr.swift` | `/Schnorr.swift` | `7b3981e580ba63f17cb2490fbb6395834c4dd0b8` | 52 |
| `Bech32.swift` | `/Bech32.swift` | `2107c8856d719c39ca34d41f2896bbb8c918f991` | 125 |
| `Hex.swift` | `/Hex.swift` | `35feff87a7ff0754286f0968cb2bd5912e5e8057` | 21 |

No other Wisp or Zap Cooking code is used. Files with more than one author (such as `Nip19.swift`, `NostrEvent.swift`, `NostrKey.swift`) are deliberately excluded, and their functionality is written fresh.

```
MIT License

Copyright (c) 2025 Barry Deen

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

## 2. swift-secp256k1

- **Source:** [21-DOT-DEV/swift-secp256k1](https://github.com/21-DOT-DEV/swift-secp256k1), used as a Swift Package Manager dependency (product `P256K`), not vendored into this repository.
- **Version:** pinned `exact: "0.23.0"` in `Package.swift` (commit `21d46dd1d11737b77d15bd23468f989b24bc7f40`). Sections 2–4 are taken from this version; changing the pin means re-taking them.
- **License:** MIT. Text below is the LICENSE file at `0.23.0`.

```
MIT License

Copyright (c) 2026 Timechain Software Initiative, Inc.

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

## 3. libsecp256k1 (bundled inside swift-secp256k1)

- **Source:** [bitcoin-core/secp256k1](https://github.com/bitcoin-core/secp256k1) `v0.7.1` (commit `1a53f4961f337b4d166c25fce72ef0dc88806618`), vendored by swift-secp256k1 `0.23.0` into its `libsecp256k1` target (`subtree.yaml`). This C library is compiled into the app.
- **License:** MIT. Text below is `Vendor/secp256k1/COPYING` at swift-secp256k1 `0.23.0`.

```
Copyright (c) 2013 Pieter Wuille

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## 4. SwiftCrypto (portions bundled inside swift-secp256k1)

- **Source:** [apple/swift-crypto](https://github.com/apple/swift-crypto) `4.3.0` (commit `fa308c07a6fa04a727212d793e761460e41049c3`). swift-secp256k1 `0.23.0` extracts a few SwiftCrypto files (errors, digest and signature protocols, `SecureBytes`, ASN.1 helpers) into `Sources/Shared/swift-crypto/`, and its `SharedSourcesPlugin` compiles them into the `P256K` target this app uses. Eight more files in `Sources/Shared/` (such as `HashDigest.swift` and `SafeCompare.swift`) are SwiftCrypto files modified by Timechain Software Initiative, Inc., and say so in their headers.
- **License:** Apache License 2.0. The project's NOTICE and LICENSE at `4.3.0` follow.

```
                            The SwiftCrypto Project
                            =======================

Please visit the SwiftCrypto web site for more information:

  * https://github.com/apple/swift-crypto

Copyright 2019 The SwiftCrypto Project

The SwiftCrypto Project licenses this file to you under the Apache License,
version 2.0 (the "License"); you may not use this file except in compliance
with the License. You may obtain a copy of the License at:

  https://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

Also, please refer to each LICENSE.<component>.txt file, which is located in
the 'license' directory of the distribution file, for the license terms of the
components that this product depends on.

-------------------------------------------------------------------------------

This product contains test vectors from Google's wycheproof project.

  * LICENSE (Apache License 2.0):
    * https://github.com/C2SP/wycheproof/blob/31387e2cd596587c859c611027b6a44d2e2b65ff/LICENSE
  * HOMEPAGE:
    * https://github.com/google/wycheproof

---

This product contains a derivation of various files from SwiftNIO.

  * LICENSE (Apache License 2.0):
    * https://www.apache.org/licenses/LICENSE-2.0
  * HOMEPAGE:
    * https://github.com/apple/swift-nio
```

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

## 5. Test data and bundled content

- **NIP-44 test vectors:** `Tests/NostrCoreTests/Resources/nip44.vectors.json`, used only by tests. Source: [`paulmillr/nip44/javascript/test/nip44.vectors.json`](https://github.com/paulmillr/nip44/blob/671a1f04bcfacaf125b0db68adc45bc9ce0e763b/javascript/test/nip44.vectors.json) at commit `671a1f04bcfacaf125b0db68adc45bc9ce0e763b`, git blob `8be2b7b`. That file is byte-identical to the copy at the repository root, and its sha256 (`269ed0f6…5040`) equals the checksum NIP-44 publishes; a test checks it. Author: Paul Miller, who wrote the NIP-44 spec and its vectors. License: the **Unlicense**, from `javascript/LICENSE` in that repository (text below). Note that `javascript/package.json` declares `"license": "MIT"`; both terms permit including the file. The repository root declares no license, which is why the `javascript/` copy is cited.

```
This is free and unencumbered software released into the public domain.

Anyone is free to copy, modify, publish, use, compile, sell, or
distribute this software, either in source code form or as a compiled
binary, for any purpose, commercial or non-commercial, and by any
means.

In jurisdictions that recognize copyright laws, the author or authors
of this software dedicate any and all copyright interest in the
software to the public domain. We make this dedication for the benefit
of the public at large and to the detriment of our heirs and
successors. We intend this dedication to be an overt act of
relinquishment in perpetuity of all present and future rights to this
software under copyright law.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS BE LIABLE FOR ANY CLAIM, DAMAGES OR
OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
OTHER DEALINGS IN THE SOFTWARE.

For more information, please refer to <https://unlicense.org>
```
- **Daily Wisdom texts:** `Sources/GratefulDayCore/Resources/wisdom.json` (ships in the app) is exported from Grateful Day's own web app (`spe1020/gratefulday`, MIT, © 2026 Seth Sager). The quoted passages are public-domain texts and translations, attributed per item in each item's `provenance`; the interpretations and prompts are Grateful Day's own writing.
- **Daily Affirmations:** `Sources/GratefulDayCore/Resources/affirmations.json` (ships in the app) is exported from Grateful Day's own web app (`spe1020/gratefulday`, MIT, © 2026 Seth Sager; `src/lib/data/dailyAffirmations.ts` at 2b15ce6, unchanged since a33f42c). The 366 lines are Grateful Day's own writing (gratefulday commit 145863a and PR #37), with no third-party source.
- **Daily Readers passages:** `Sources/GratefulDayCore/Resources/readers.json` (ships in the app) is exported from Grateful Day's own web app (`spe1020/gratefulday`, MIT, © 2026 Seth Sager; `src/lib/data/teachings.json` at 1f121d8, which includes #55). It holds only passages checked against the editions below and copied exactly. Each item records its work, reference, edition, translator, year, rights basis and source URL. Flagged items carry no text.
  - Christian, World English Bible (public-domain-us, 28 passages): World English Bible (protocanon edition, eBible.org engwebp, updated 2026-10-30).
  - Christian, King James Version (public-domain-us, 13 passages): King James Version (1769 Oxford standard text, eBible.org kjv).
  - Buddhist, Bhikkhu Sujato (cc0, 30 passages): SuttaCentral (per-text URL recorded per item).
  - Taoist, Herbert A. Giles (public-domain-us, 15 passages): Chuang Tzu: Mystic, Moralist, and Social Reformer, translated by Herbert A. Giles (1889), Project Gutenberg #59709.
  - Taoist, James Legge (public-domain-us, 15 passages): The Tao Teh King, translated by James Legge (Sacred Books of the East vol. 39, 1891), Project Gutenberg #216.
  - Stoic, George Long (public-domain-us, 30 passages): A Selection from the Discourses of Epictetus with the Encheiridion, translated by George Long (1877), Project Gutenberg #10661; The Thoughts of the Emperor Marcus Aurelius Antoninus, translated by George Long (1862), Project Gutenberg #15877.
  - Islamic, Marmaduke Pickthall (public-domain-us, 30 passages): The Meaning of the Glorious Koran, an explanatory translation by Marmaduke Pickthall (Alfred A. Knopf, New York (printed in England), 1930); The Meaning of the Glorious Koran, an explanatory translation by Marmaduke Pickthall (George Allen & Unwin, London, 1930).
  - Jewish, Jewish Publication Society (public-domain-us, 30 passages): The Holy Scriptures According to the Masoretic Text: A New Translation (Jewish Publication Society, 1917), via Sefaria.
- **Web interop fixtures:** `Tests/GratefulDayCoreTests/Fixtures/` and `Tests/NostrCoreTests/Resources/nostr_tools_cases.json` were generated by running Grateful Day's own web code (`spe1020/gratefulday`, MIT, © 2026 Seth Sager) with nostr-tools (Unlicense) and Nostrify — outputs only, no code copied.
