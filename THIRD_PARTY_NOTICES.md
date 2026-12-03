# Third-party sources and assets

The root MIT license covers original WindowPal code and documentation. It does
not relicense third-party artwork, source files, or dependencies.

## VPet artwork and source metadata

Original character: 萝莉斯 / vup. Copyright: 虚拟主播模拟器制作组.
Source: https://github.com/LorisYounger/VPet
Pinned revision: `fe7276d66122e8da986fa799244bf1989edab41a`.

Original artwork is included free of charge in `phone/Resources/VPet/` and
`previews/window-performance/assets/`. PNG bytes are preserved; filenames and
JSON indices adapt them for native iPhone playback. Each directory includes
source hashes and the full original README containing the **动画版权声明与授权**.
The artwork follows those separate terms, not the root MIT license or VPet's
Apache-2.0 code license. Please read the full bundled terms before redistribution
or commercial use; preserve attribution, the project link and authorization text.

- [Full original artwork terms](phone/Resources/VPet/licenses/VPet-UPSTREAM-README.md#动画版权声明与授权)
- [Original VPet code license](phone/Resources/VPet/licenses/VPet-CODE-LICENSE.txt)
- [Asset attribution](phone/Resources/VPet/ATTRIBUTION.md)

## External OM6 protocol implementation

The build wrappers compile against an external local checkout of
https://github.com/sameeeeeeep/dji-gimbal-mac-control at
`0520bc40523e476585a633fb313ee1a35ed36a77`.
Its protocol/Gimbal source is **not included in this repository**, and no compiled
app or binary containing it is published here. The upstream repository metadata
reported no license on 2026-12-03; WindowPal does not grant rights to that source.
Resolve its permission terms or replace that dependency before redistributing a
compiled product. A public source reference is not a substitute for a license.

## Research references

[references.tsv](references.tsv) records fixed snapshots used during exploration.
VPet supplies the selected artwork; ShimejiHTML5, Shimeji-ee and Super-LOOI informed
interaction and scheduling design. Ba-Chan, ZENIT, controlanything and om-research
are historical design/protocol references. These repositories are not vendored
or automatically treated as MIT-licensed WindowPal code.

`ws` is installed separately through npm; its package retains its own MIT license.
