# `ui2.contrast`

Opt-in pure-V W3C WCAG 2.1/2.2 color contrast, sRGB alpha compositing, foreground selection, minimal-shift contrast repair, and hex parsing/formatting (`import ui2.contrast`), using only stdlib `math` and zero global mutable state.

## Usage

```v
import ui2.contrast

bg := contrast.parse_hex('#ffffff')!
fg := contrast.parse_hex('#777777')!
if !contrast.meets(fg, bg, .aa_normal)! {
	fixed := contrast.adjust_for_contrast(fg, bg, contrast.min_ratio(.aa_normal))!
	_ := fixed.hex_rgb()
}
```

## Semantics

- **WCAG 2.1/2.2 Luminance & Ratio**: `relative_luminance` uses the standard `0.04045` sRGB linearization threshold and `(0.2126, 0.7152, 0.0722)` weights. `contrast_ratio` and `meets` require an opaque backdrop (`bg.a == 255`) and composite semi-transparent foregrounds via `composite_over` before computing `(L1 + 0.05) / (L2 + 0.05)`.
- **Thresholds**: `min_ratio` returns `3.0` (`aa_ui`, `aa_large`), `4.5` (`aa_normal`, `aaa_large`), and `7.0` (`aaa_normal`).
- **Selection & Repair**: `pick_foreground` selects the highest-contrast candidate (1..256 entries, breaking ties by first occurrence). `adjust_for_contrast` binary-searches the smallest blend fraction `t` toward black or white whose quantized `Rgba` meets `min_target` (picking the smaller blend fraction `t` when both directions reach `min_target`), failing closed when `min_target` is unreachable on `bg`.
- **Hex Formatting**: `parse_hex` accepts `#rgb`, `#rgba`, `#rrggbb`, and `#rrggbbaa` (with optional `#`); `hex_rgb` and `hex_rgba` emit lowercase `#rrggbb` and `#rrggbbaa`.
