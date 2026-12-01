"""Share links for each release in the changelog.

A link like /changelog/#12 shows the same preview everywhere, because Discord, Slack and other sites never see the
part after #. So after each build this writes a page per release at /changelog/<version>/ (for example
/changelog/1.2/) with that release's title, its first few changes and a preview card image. Anyone who opens the
link is sent straight on to the release on the changelog page. Each release heading on the changelog page also gets
a small "Copy link" button that copies its share link.

Share links look like https://plugin.danikakes.dev/changelog/1.2/
"""

from __future__ import annotations

import hashlib
import html
import io
import logging
import re
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

log = logging.getLogger("mkdocs.hooks.changelog_share")

CHANGELOG = "changelog.md"
FONT = Path(__file__).parent / "fonts" / "Roboto.ttf"

# The Danikakes colours, from stylesheets/danikakes.css (dark scheme).
BG = (24, 22, 27)              # --md-default-bg-color
CARD = (31, 28, 35)            # --card-bg
TEXT = (236, 233, 240)
MUTED = (160, 155, 170)
BULLET = (147, 150, 204)       # --md-primary-fg-color--light
BRAND = [(108, 112, 179), (121, 104, 159), (132, 88, 99), (121, 104, 159), (108, 112, 179)]  # --brand-grad
LIGHT = [(169, 172, 236), (199, 163, 208), (224, 169, 182)]                                 # --text-grad
THEME_COLOR = "#7276b8"        # the side strip of a Discord embed

W, H = 1200, 630
PAD = 72
SHOWN = 4                      # changes listed on the card
IN_DESCRIPTION = 3             # changes listed in the text under the title

_state: dict = {}


# ---- Reading the changelog --------------------------------------------------------------------------------------


def _plain(text: str) -> str:
    """Markdown to plain text: links keep their words, code and bold lose their marks."""
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"[*`]|(?<!\w)_+|_+(?!\w)", "", text)  # keeps the underscores inside names like max_distance
    return re.sub(r"\s+", " ", text).strip()


def _summary(item: str) -> str:
    """One line for a change: its bold lead ("Fog matches Unreal's"), or the start of its first sentence."""
    lead = re.match(r"\*\*(.+?)\*\*\s*(.*)", item, re.S)
    if lead:
        head, rest = lead.group(1).strip(), lead.group(2)
        if head.endswith(":"):  # "**Fixed:** what was fixed" keeps the label and the start of the text
            return f"{head} {_plain(rest)}"
        return _plain(head).rstrip(".")
    return re.sub(r"\s*\([^)]*\)", "", _plain(item)).split(". ")[0].rstrip(".")  # drops "(see Troubleshooting)"


def _changes(section: str) -> list[str]:
    """The top-level bullets of a release, each as one line. Bullets with a bold lead come first, as those are
    the headline changes; the rest keep their order after them."""
    items: list[str] = []
    for line in section.splitlines():
        if re.match(r"[-*] ", line):
            items.append(line[2:])
        elif items and line.startswith((" ", "\t")) and line.strip():
            items[-1] += " " + line.strip()
    items.sort(key=lambda item: not item.startswith("**"))
    return [_summary(i) for i in items]


def _intro(section: str) -> str:
    """The first sentence of the paragraph before a release's first bullet or subheading, if it has one."""
    paragraph = []
    for line in section.strip().splitlines():
        if not line.strip() or re.match(r"[-*] |#|>|<|!!!|\?\?\?|```|\|", line):
            break
        paragraph.append(line)
    text = _plain(" ".join(paragraph))
    return re.split(r"(?<=[.!?:])\s", text)[0].rstrip(":") if text else ""


def _heading(title: str) -> dict | None:
    """ "0.10.0 (beta), The Character Update, 2026-11-20" -> version, tag, name and date."""
    match = re.match(r"v?(\d[\w.\-]*)(.*)", title)
    if not match:
        return None
    rest = match.group(2)
    tags = re.findall(r"\(([^)]*)\)", rest)
    parts = [p.strip(" :-") for p in re.split(r"[,–—]", re.sub(r"\([^)]*\)", "", rest))]
    dates = [p for p in parts if re.fullmatch(r"\d{4}-\d{2}-\d{2}|\w+ \d{1,2},? \d{4}|\d{1,2} \w+ \d{4}", p)]
    return {
        "version": match.group(1),
        "tag": tags[0].strip() if tags else "",                       # "unreleased", "beta"
        "name": ", ".join(p for p in parts if p and p not in dates),  # "The Character Update"
        "date": dates[0] if dates else "",
    }


def _levels(toc, level: int):
    for entry in toc:
        if entry.level == level:
            yield entry
        yield from _levels(entry.children, level)


def _releases(markdown: str, toc) -> list[dict]:
    """Each "## <version>" section with the anchor the theme gave its heading."""
    headings = list(_levels(toc, 2))
    sections = re.split(r"^## .*$", markdown, flags=re.M)[1:]
    releases, seen = [], set()
    for heading, section in zip(headings, sections):
        parsed = _heading(_plain(html.unescape(heading.title)))
        if not parsed or parsed["version"] in seen:
            continue
        seen.add(parsed["version"])
        releases.append({
            **parsed,
            "anchor": heading.id,
            "intro": _intro(section),
            "changes": _changes(section),
            "source": section,
        })
    return releases


# ---- The preview card -------------------------------------------------------------------------------------------


def _font(size: int, weight: int) -> ImageFont.FreeTypeFont:
    font = ImageFont.truetype(str(FONT), size)
    font.set_variation_by_axes([weight, 100])
    return font


def _gradient(width: int, height: int, stops: list[tuple]) -> Image.Image:
    """A left-to-right gradient through the given colours."""
    strip = Image.new("RGB", (len(stops), 1))
    for x, colour in enumerate(stops):
        strip.putpixel((x, 0), colour)
    return strip.resize((max(width, 1), max(height, 1)), Image.BILINEAR)


def _gradient_text(card: Image.Image, xy: tuple[int, int], text: str, font, stops) -> int:
    """Draws text filled with a gradient; returns its width."""
    left, top, right, bottom = font.getbbox(text)
    mask = Image.new("L", (right, bottom))
    ImageDraw.Draw(mask).text((0, 0), text, font=font, fill=255)
    card.paste(_gradient(right, bottom, stops), xy, mask)
    return right


def _fit(draw: ImageDraw.ImageDraw, text: str, font, width: int) -> str:
    """Shortens text with an ellipsis until it fits on one line."""
    if draw.textlength(text, font=font) <= width:
        return text
    # End at the first comma that still fills half the line, rather than cutting a word off.
    for cut in [m.start() for m in re.finditer(r", | - | – | — |; ", text)]:
        length = draw.textlength(text[:cut], font=font)
        if length > width:
            break
        if length > width * 0.5:
            return text[:cut]
    while text and draw.textlength(text + "…", font=font) > width:
        text = text[:-1]
    return text.rstrip(" ,;:-") + "…"


def _logo(config, size: int) -> Image.Image | None:
    """The header logo (white), as a square image of the given size."""
    name = (config.theme.get("logo") or "").strip()
    path = Path(config.docs_dir) / name if name else None
    if not path or not path.is_file():
        return None
    try:
        if path.suffix.lower() == ".svg":
            import resvg_py

            image = Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_path=str(path), width=size * 2, dpi=96.0))))
        else:
            image = Image.open(path)
        image = image.convert("RGBA")
        image.thumbnail((size, size), Image.LANCZOS)
        return image
    except Exception as error:  # a logo that won't render leaves the card without it, not the build broken
        log.info("changelog_share: left the logo off the cards (%s)", error)
        return None


def _card(plugin: str, release: dict, logo: Image.Image | None) -> bytes:
    card = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(card)

    # A soft lavender glow in the top right, and the rolling header gradient along the top edge.
    glow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(glow).ellipse((W - 460, -360, W + 320, 320), fill=80)
    glow = glow.filter(ImageFilter.GaussianBlur(110))
    card.paste(_gradient(W, H, BRAND[:3]), (0, 0), glow)
    card.paste(_gradient(W, 10, BRAND), (0, 0))

    # Plugin name and "Changelog".
    x, y = PAD, 62
    if logo:
        card.paste(logo, (x, y + (52 - logo.height) // 2), logo)
        x += logo.width + 20
    name_font = _font(34, 700)
    draw.text((x, y + 6), plugin, font=name_font, fill=TEXT)
    x += int(draw.textlength(plugin, font=name_font))
    draw.text((x, y + 6), "  ·  Changelog", font=_font(34, 400), fill=MUTED)
    if release["date"]:
        date_font = _font(28, 500)
        draw.text((W - PAD - draw.textlength(release["date"], font=date_font), y + 11), release["date"],
                  font=date_font, fill=MUTED)

    # "Version 1.2", and a pill for a tag such as "unreleased" or "beta".
    big = _font(80, 800)
    width = _gradient_text(card, (PAD - 4, 146), f"Version {release['version']}", big, LIGHT)
    if release["tag"]:
        pill_font = _font(26, 700)
        label = release["tag"].capitalize()
        left = PAD + width + 24
        right = left + int(draw.textlength(label, font=pill_font)) + 40
        draw.rounded_rectangle((left, 182, right, 230), radius=24, outline=BULLET, width=3, fill=CARD)
        draw.text((left + 20, 190), label, font=pill_font, fill=BULLET)

    # The release's name, if it has one ("The Character Update"), then the first few changes.
    top, shown = 280, SHOWN
    if release["name"]:
        name_font = _font(38, 600)
        draw.text((PAD, 252), _fit(draw, release["name"], name_font, W - 2 * PAD), font=name_font, fill=TEXT)
        top, shown = 330, SHOWN - 1
    changes = release["changes"]
    item_font = _font(33, 500)
    item_colour = (206, 202, 214) if release["name"] else TEXT
    for i, change in enumerate(changes[:shown]):
        line_y = top + i * 58
        draw.ellipse((PAD, line_y + 14, PAD + 12, line_y + 26), fill=BULLET)
        draw.text((PAD + 34, line_y), _fit(draw, change, item_font, W - 2 * PAD - 34), font=item_font,
                  fill=item_colour)
    if not changes:
        draw.text((PAD, top), "See what changed in this release", font=item_font, fill=item_colour)

    # Fade the last line out when there is more to read.
    more = len(changes) - shown
    if more > 0:
        fade_top, fade_bottom = top + (shown - 1) * 58 - 6, top + shown * 58
        fade = Image.linear_gradient("L").resize((W, fade_bottom - fade_top))
        card.paste(Image.new("RGB", fade.size, BG), (0, fade_top), fade)

    # Footer: how many more, and where to read them.
    foot_y = H - 92
    draw.line((PAD, foot_y - 26, W - PAD, foot_y - 26), fill=(47, 42, 51), width=2)
    if more > 0:
        draw.text((PAD, foot_y), f"+ {more} more change{'s' if more != 1 else ''}", font=_font(28, 500), fill=MUTED)
    cta_font = _font(30, 700)
    cta = "Read the full changelog"
    arrow = 34  # drawn, as Roboto has no arrow
    cta_x = W - PAD - arrow - 14 - int(draw.textlength(cta, font=cta_font))
    _gradient_text(card, (cta_x, foot_y - 2), cta, cta_font, LIGHT)
    mid = foot_y + 18
    draw.line((W - PAD - arrow, mid, W - PAD - 2, mid), fill=LIGHT[2], width=4)
    draw.line((W - PAD - 13, mid - 11, W - PAD - 2, mid, W - PAD - 13, mid + 11), fill=LIGHT[2], width=4, joint="curve")

    out = io.BytesIO()
    card.save(out, "PNG", optimize=True)
    return out.getvalue()


# ---- The share pages --------------------------------------------------------------------------------------------


def _title(plugin: str, release: dict) -> str:
    version = f"{plugin} {release['version']}"
    title = f"Coming in {version}" if release["tag"].lower() == "unreleased" else f"What's new in {version}"
    return f"{title}: {release['name']}" if release["name"] else title


def _description(release: dict) -> str:
    changes = release["changes"]
    listed = IN_DESCRIPTION - 1 if release["intro"] else IN_DESCRIPTION
    lines = [release["intro"]] if release["intro"] else []
    lines += [f"• {c}" for c in changes[:listed]]
    more = len(changes) - listed
    lines.append(f"+ {more} more. Read the full changelog." if more > 0 else "Read the full changelog.")
    return "\n".join(lines)


def _page(plugin: str, release: dict, share_url: str, image_url: str) -> str:
    title = _title(plugin, release)
    target = f"../#{release['anchor']}"
    e = lambda s: html.escape(s, quote=True)  # noqa: E731
    description = e(_description(release))
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(title)}</title>
<meta name="description" content="{description}">
<meta name="robots" content="noindex">
<meta name="theme-color" content="{THEME_COLOR}">
<meta property="og:type" content="article">
<meta property="og:site_name" content="{e(plugin)}">
<meta property="og:title" content="{e(title)}">
<meta property="og:description" content="{description}">
<meta property="og:url" content="{e(share_url)}">
<meta property="og:image" content="{e(image_url)}">
<meta property="og:image:width" content="{W}">
<meta property="og:image:height" content="{H}">
<meta property="og:image:alt" content="{e(title)}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{e(title)}">
<meta name="twitter:description" content="{description}">
<meta name="twitter:image" content="{e(image_url)}">
<meta http-equiv="refresh" content="0; url={e(target)}">
<script>location.replace({target!r});</script>
<style>body{{background:#18161b;color:#ece9f0;font:16px system-ui,sans-serif;padding:2rem}}a{{color:#b3b5e6}}</style>
</head>
<body><p><a href="{e(target)}">{e(title)}: read the changelog</a></p></body>
</html>
"""


# ---- The "Copy link" buttons on the changelog page --------------------------------------------------------------

LINK_ICON = ('<svg class="link" viewBox="0 0 24 24" aria-hidden="true"><path d="M3.9 12c0-1.71 1.39-3.1 3.1-3.1h4V7H7'
             'c-2.76 0-5 2.24-5 5s2.24 5 5 5h4v-1.9H7c-1.71 0-3.1-1.39-3.1-3.1zM8 13h8v-2H8v2zm9-6h-4v1.9h4c1.71 0 '
             '3.1 1.39 3.1 3.1s-1.39 3.1-3.1 3.1h-4V17h4c2.76 0 5-2.24 5-5s-2.24-5-5-5z"/></svg>')
CHECK_ICON = ('<svg class="check" viewBox="0 0 24 24" aria-hidden="true">'
              '<path d="M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z"/></svg>')

BUTTON_CSS = """
.md-typeset h2 .changelog-share {
  display: inline-flex; align-items: center; gap: .35em; margin-left: .8em; padding: .25em .75em;
  vertical-align: middle; font: inherit; font-size: .6rem; font-weight: 500; letter-spacing: normal; line-height: 1.4;
  color: var(--md-default-fg-color--light); background: var(--md-default-fg-color--lightest);
  border: 0; border-radius: 1em; cursor: pointer; transition: color .25s, background-color .25s;
}
.md-typeset h2 .changelog-share:hover,
.md-typeset h2 .changelog-share:focus-visible { color: var(--md-default-fg-color); background: var(--md-default-fg-color--lighter); }
.md-typeset h2 .changelog-share svg { width: 1.15em; height: 1.15em; fill: currentColor; }
.md-typeset h2 .changelog-share .check,
.md-typeset h2 .changelog-share.copied .link { display: none; }
.md-typeset h2 .changelog-share.copied .check { display: inline; }
.md-typeset h2 .changelog-share.copied { color: var(--md-primary-fg-color--light, var(--md-primary-fg-color)); }
"""

BUTTON_JS = """
document.addEventListener("click", function (event) {
  var button = event.target.closest(".changelog-share");
  if (!button) return;
  var url = button.dataset.share, label = button.querySelector("span");
  function done() {
    button.classList.add("copied");
    label.textContent = "Copied";
    clearTimeout(button.timer);
    button.timer = setTimeout(function () { button.classList.remove("copied"); label.textContent = "Copy link"; }, 1600);
  }
  function fallback() {
    var field = document.createElement("textarea");
    field.value = url;
    field.style.position = "fixed";
    field.style.opacity = "0";
    document.body.appendChild(field);
    field.select();
    try { if (document.execCommand("copy")) done(); } finally { field.remove(); }
  }
  if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(url).then(done, fallback);
  else fallback();
});
"""


def _button(share_url: str) -> str:
    e = html.escape
    return (f'<button class="changelog-share" type="button" data-share="{e(share_url)}" '
            f'title="Copy a link to this release that shows a preview card in Discord and other sites">'
            f'{LINK_ICON}{CHECK_ICON}<span>Copy link</span></button>')


def on_page_content(html_content, page, config, files):
    if page.file.src_uri == CHANGELOG:
        _state["releases"] = _releases(page.markdown, page.toc)
        _state["url"] = page.url  # "changelog/"
    return html_content


def on_post_page(output, page, config):
    """Adds a "Copy link" button to each release heading. This runs after the search index and the table of
    contents are made, so the buttons stay out of both."""
    if page.file.src_uri != CHANGELOG or not config.site_url or not _state.get("releases"):
        return output
    for release in _state["releases"]:
        share_url = f"{config.site_url}{_state['url']}{release['version']}/"
        output = re.sub(rf'(<h2 id="{re.escape(release["anchor"])}".*?)(</h2>)',
                        lambda m: m.group(1) + _button(share_url) + m.group(2), output, count=1, flags=re.S)
    return output.replace("</body>", f"<style>{BUTTON_CSS}</style>\n<script>{BUTTON_JS}</script>\n</body>", 1)


def on_post_build(config):
    releases = _state.pop("releases", None)
    page_url = _state.pop("url", "changelog/")
    if not releases:
        return
    site_url = config.site_url
    if not site_url:
        log.warning("changelog_share: set site_url in mkdocs.yml so the share links can point at their images")
        return

    plugin = config.site_name
    logo = _logo(config, 52)
    for release in releases:
        folder = Path(config.site_dir) / page_url / release["version"]
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "card.png").write_bytes(_card(plugin, release, logo))
        # Sites cache previews by image address, so the address changes whenever the release's text does.
        stamp = hashlib.sha1(release["source"].encode()).hexdigest()[:8]
        share_url = f"{site_url}{page_url}{release['version']}/"
        (folder / "index.html").write_text(
            _page(plugin, release, share_url, f"{share_url}card.png?v={stamp}"), encoding="utf-8"
        )
    log.info("changelog_share: share links for %d releases, e.g. %s%s%s/",
             len(releases), site_url, page_url, releases[0]["version"])
