# Attribution

Caelo is built on other people's work. This file records what came from where, so that
copyright holders are credited and license obligations stay traceable.

Every entry names the upstream project, its license, the exact commit or tag the material
came from, and what we changed. When code is copied into this tree, its original copyright
headers are preserved and an `SPDX-License-Identifier` line is added or kept.

## Dependencies

These are consumed as ordinary dependencies, not copied into this tree.

| Project | License | Version | Notes |
| --- | --- | --- | --- |
| [Xray-core](https://github.com/XTLS/Xray-core) | MPL-2.0 | v26.12.22 | VLESS (REALITY, TLS, Vision, XHTTP) and its TUN input, imported as a Go module by the core and used as published. MPL-2.0 is file-level copyleft compatible with GPL-3.0: its files stay under MPL in a larger GPL work. Updated with `scripts/update-xray.sh`. |
| [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go) | MIT | v3.1.20260814 | The AmneziaWG implementation, used as published. |
| [GopherLua](https://github.com/yuin/gopher-lua) | MIT | v1.1.2 | Runs bundled datagram and stream functions shared by the application and diagnostic command. |
| [gozxing](https://github.com/makiuchi-d/gozxing) | MIT | v0.1.1 | Локальное чтение QR-кодов в SteamOS и OpenWrt. |
| [crypto](https://github.com/dart-lang/core/tree/main/pkgs/crypto) | BSD-3-Clause | 3.0.7 | SHA-256 digests for the local masking profile history. |
| [wireguard-go](https://git.zx2c4.com/wireguard-go/) | MIT | via `amneziawg-go` | Upstream of `amneziawg-go`; its copyright notices travel with that dependency. |
| [file_selector](https://github.com/flutter/packages/tree/main/packages/file_selector/file_selector) | BSD-3-Clause | 1.1.0 | Used as published to open the operating system file picker for local `.conf` import. |
| [device_info_plus](https://github.com/fluttercommunity/plus_plugins/tree/main/packages/device_info_plus/device_info_plus) | BSD-3-Clause | 13.3.0 | Used as published to read the device's own name and OS version for the subscription's list of devices. |
| [app_links](https://github.com/llfbandit/app_links) | Apache-2.0 | 7.2.2 | Used as published to receive `caelo://add` links on Android, iOS, macOS, Windows and Linux (#163). On Windows its `SendAppLinkToInstance` hands a link to the window already open. |
| [mobile_scanner](https://github.com/juliansteenbakker/mobile_scanner) | BSD-3-Clause | 7.4.2 | Used as published to read a subscription's QR code with the camera at sign-in. On Android it bundles Google ML Kit's barcode model, which runs on the device. |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | MIT, with BSD-2-Clause components (`bsdiff`/`bspatch`) | 2.9.x | The macOS updater, used as published. Its own signature check is left in place and supplemented rather than replaced: see `docs/updates.md`. |

## Forks

None. Caelo carries no patch series against any upstream, by design — see the architecture
note in the README for why the alternative was rejected.

## Copied material

| What | From | License | Where |
| --- | --- | --- | --- |
| Datagram and stream functions, Lua helpers and four packet samples | [bol-van/zapret2 v1.0.9](https://github.com/bol-van/zapret2/tree/7ed891086e276c9b749825d4d4b4d4e23180a593) | MIT, © 2016–2026 bol-van | [functions and samples](core/internal/zapret2/zapret2/), [source notes](core/ATTRIBUTION.md#zapret2) |
| The declarations of `ctl_info`, `sockaddr_ctl` and `CTLIOCGINFO`, and the approach of locating the tunnel's descriptor by scanning for a utun control socket | [wireguard-apple](https://github.com/WireGuard/wireguard-apple) | MIT | `ios/CaeloPacketTunnel/CaeloPacketTunnel-Bridging-Header.h`, `PacketTunnelProvider.swift` |
| Flag glyphs: the regional-indicator part of the Twemoji Mozilla font (`Twemoji.Mozilla.ttf`, release v0.7.0), cut with `pyftsubset` to U+1F1E6–U+1F1FF and the ligatures that join them (#168) | [twemoji-colr](https://github.com/mozilla/twemoji-colr), artwork from [Twemoji](https://github.com/twitter/twemoji) © Twitter, Inc and other contributors | Artwork CC-BY-4.0; the font build Apache-2.0 | `assets/fonts/CaeloFlags.ttf`, see `assets/fonts/README.md` |

`<sys/kern_control.h>` is not in the iOS SDK, so those three declarations have
to be reproduced by anyone who needs them; the ABI is public and stable. The
scanning approach is theirs, and it exists because the documented-looking
alternative — reading `packetFlow`'s `socket.fileDescriptor` key path — is
undocumented and stops working.

Anything else copied file-by-file gets a row above, with the source path, the upstream
commit, and the license it arrived under.

If the netstack `tun.Device` in `core/` ends up adapted from sing-box's
`transport/wireguard/device_stack.go` rather than written from scratch, it belongs in this
section with the commit it came from. Both projects are GPL-3.0-or-later, so the reuse is
permitted; the attribution is still owed.


## Third-party licenses

The full dependency license inventory is generated during release rather than maintained
by hand. See `THIRD_PARTY_LICENSES.md` in the release artifacts.

## gozxing v0.1.1

MIT License

Copyright (c) 2018 Daisuke MAKIUCHI (MakKi; makki_d)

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


========================================================================
Original zxing License
Copyright 2007-2018 ZXing authors
========================================================================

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
