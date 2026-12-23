Android uses `Noto-COLRv1.ttf` throughout the app, registered as the Flutter
font family `NotoColorEmoji`. The editor, pickers, and chat text share this
single font. Its scalable color outlines keep enlarged emoji sharp.
iOS continues to use its system emoji font.

Source: https://github.com/googlefonts/noto-emoji/blob/v2.051/fonts/Noto-COLRv1.ttf
License: SIL Open Font License 1.1, in `../licenses/noto_emoji.txt`.
SHA-256: `0ae57fe58645638523ba35f388d93739d292539a9acb84df5700c81b1e1a28d2`.

## Figtree

The app's typeface on all platforms, registered as the Flutter font family
`Figtree` (see `appFontFamily`). Bundled as static weights 300 to 900 plus
regular italic, so nothing is fetched at runtime. Letters it lacks, such as
Arabic, fall back to the system font.

Source: https://github.com/erikdkennedy/figtree/tree/v2.0.3/fonts/ttf
License: SIL Open Font License 1.1, in `../licenses/figtree.txt`.
SHA-256:

- `Figtree-Light.ttf`: `1106f4315201909c39a6f6dd40a4ab2ac6b23fea24ded6cfb27118673fa9a05f`
- `Figtree-Regular.ttf`: `e6f1cae136bc7ea35fec04ffce4617d5e9137ac8844d6a5df619bcd5368ea4ee`
- `Figtree-Italic.ttf`: `5983a0320ffe6776f3a7b848a3b8eac72706e23121977787490b80ef06599439`
- `Figtree-Medium.ttf`: `e605259d449b9f0e34dd935abb3d75d4f86759e5b947af6d11d9a7db28c8b3fd`
- `Figtree-SemiBold.ttf`: `a63306f13cbf3864b092672073864b71df0bfd0cfc2e873c9e3e3a6b075eb574`
- `Figtree-Bold.ttf`: `2a33fa55aa9411948d2ae776ffa9eaf97d72b8847b34857e7d59d6c8e26c563e`
- `Figtree-ExtraBold.ttf`: `31990321d2ea87d80497fc046eca0b783d1f90c1e577c8511d66a97a80f4234b`
- `Figtree-Black.ttf`: `667d678b7ced2f9824ede1332134abafb5242567b6add3b0b897bf6bdcff663d`

## MyIcons

The app's monochrome icons, generated from the SVGs in `../icons`. Never edit
the font by hand. To add or change an icon:

1. Save the SVG as `assets/icons/<snake_case_name>.svg`. It must be black on a
   square view box. Add `data-mirror-rtl="true"` to its `<svg>` element if it
   should flip in right-to-left layouts.
2. Run `python3 scripts/generate_icon_font.py`.
3. Use `MyIcon(MyIcons.<camelCaseName>)` and fully restart the app.

`flutter test test/visual/elements/my_icon_font_test.dart` checks that every
glyph looks like its SVG.
