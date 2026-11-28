---
hide:
  - toc
---

# Demo

**Walk through the Sound Lab in your browser and hear every feature for yourself.**

Each room shows one feature: reverb in the concrete hall, voices through glass and brick, music around a corner,
cannon shots that arrive late. Put on headphones, press start, then click the game to look around.

<div class="sae-demo" id="sae-demo">
  <iframe id="sae-demo-frame" title="Sound Lab demo" allow="cross-origin-isolated; fullscreen; autoplay" hidden></iframe>
  <div class="sae-demo__start sae-demo__start--poster" id="sae-demo-start">
    <button class="md-button md-button--primary" type="button" id="sae-demo-play">Start the demo</button>
    <p>Downloads about 70 MB</p>
  </div>
</div>

<div class="sae-demo__actions">
  <button class="md-button" type="button" id="sae-demo-full">Full screen</button>
  <a class="md-button" href="/demo/game/">Open in its own tab</a>
</div>

<script>
  (() => {
    const frame = document.getElementById("sae-demo-frame");
    const start = document.getElementById("sae-demo-start");
    const load = () => {
      if (frame.src) return;
      frame.src = "/demo/game/";
      frame.hidden = false;
      start.remove();
      frame.addEventListener("load", () => frame.focus());
    };
    document.getElementById("sae-demo-play").addEventListener("click", load);
    document.getElementById("sae-demo-full").addEventListener("click", () => {
      load();
      frame.requestFullscreen?.();
      frame.focus();
    });
  })();
</script>

## Controls

| Key | Does |
|---|---|
| ++w++ ++a++ ++s++ ++d++ | Move |
| Mouse | Look around. Click the game first to lock the mouse |
| ++shift++ | Sprint |
| ++e++ | Fire a sound, press a button or open a door |
| ++tab++ | Show or hide the debug panel |
| ++f3++ | More details in the debug panel |
| ++f1++ | Effects on or off, to hear the difference |
| ++f2++ | Show the rays |
| ++f4++ ++f5++ | Show the route and cells around corners |
| ++1++ to ++6++ | Switch the falloff curve in the Attenuation Curves room |
| ++esc++ | Free the mouse |

## If it runs slowly

The demo needs your graphics card. If it stutters, turn on graphics acceleration in your browser's settings and
reload. It runs best in Chrome or Edge on a desktop. Phones and tablets aren't supported.

The same Sound Lab comes with the plugin, in `addons/spatial_audio_extended/demo/sound_lab.tscn`.
