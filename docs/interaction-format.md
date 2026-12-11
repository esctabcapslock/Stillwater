# Stillwater interaction file

An interaction file describes how a character reacts to the pointer. It lists the areas that respond, what plays
when they are pressed or dragged, and which sounds go with it. It does not depend on the animation runtime.

- File name: `<name>.stillwater.json`, next to the skeleton it belongs to (for example `hero.stillwater.json`).
- Encoding: UTF-8 JSON.
- Status: draft, format version 1.

## Overview

```json
{
  "format": "stillwater-bone-interaction",
  "version": 1,
  "scene": { "camera": { "centerX": 0, "centerY": 0, "height": 1440 },
             "aspectScale": { "wide": 1.0, "narrow": 1.15 },
             "background": "hero_bg" },
  "defaultMix": 0.2,
  "defaultAnimation": "idle",
  "targetBone": "head",
  "audioTypes": [ { "id": "music", "title": "Music", "volume": 0.5 }, { "id": "voice", "title": "Voices" } ],
  "start": [ /* actions */ ],
  "interactions": [ /* interactions */ ]
}
```

| Key | Required | Meaning |
|---|---|---|
| `format` | yes | Always `"stillwater-bone-interaction"`. |
| `version` | yes | Format version, an integer. This document describes `1`. |
| `scene` | no | Camera framing and background. Without it the camera frames the character automatically. |
| `defaultMix` | no | Crossfade time in seconds for animations that give no `mix`. Default `0.2`. |
| `defaultAnimation` | no | The animation shown when the library has no selection. Without it, the first animation `start` plays is used. |
| `targetBone` | no | Bone the eyes or gaze follow when no interaction names one. |
| `start` | no | Actions that run once when the character loads. |
| `interactions` | no | The interactive areas. Without any, the character only plays its start actions. |

Unknown keys are ignored. Unknown `type` or `do` values are skipped with a warning. A file written for a newer
version still loads.

## Scene

```json
"scene": {
  "camera": { "centerX": 0, "centerY": 0, "height": 1440 },
  "aspectScale": { "wide": 1.0, "narrow": 1.15 },
  "background": "hero_bg"
}
```

- `camera`: the visible region in skeleton coordinates. `height` is the visible height. The width follows from
  the display's aspect ratio.
- `aspectScale`: the view scale on displays wider (`wide`) or narrower (`narrow`) than the standard aspect ratio.
  `1` means no change.
- `background`: base name of a second skeleton in the same folder (`<name>.skel` or `.json`, plus `<name>.atlas`).
  It is drawn behind the character with the same camera.

## Coordinates

Polygons use skeleton coordinates. The debug overlay draws them in the same space.
Bone movement in `follow` uses units of 100 skeleton units, so `1` means 100.

## Interactions

```json
{
  "id": "head",
  "enabled": true,
  "holdDelay": 0.1,
  "area": { "polygon": [[-60, -40], [60, -40], [60, 40], [-60, 40]], "depth": 3 },
  "events": [ /* events */ ]
}
```

| Key | Required | Meaning |
|---|---|---|
| `id` | yes | Unique name, used in diagnostics. |
| `enabled` | no | `false` turns the interaction off. Default `true`. |
| `holdDelay` | no | Seconds the button must be held before `press`, `drag` and `release` apply. Releasing earlier does nothing. Default `0`. |
| `area` | no | Where the pointer hits. An area with no events still captures the pointer, so it can block the areas behind it. Without `area` there is no hit area. |
| `events` | yes | What happens, in order. |

### Area

- `polygon`: three or more `[x, y]` points in skeleton coordinates, in drawing order.
- `depth`: integer. Where areas overlap, the higher `depth` is hit first. Equal depths go by file order, and the
  first one wins.

## Events

An event is one object with a trigger (`type`) and an action (`do`). Events that share a trigger run in file
order.

```json
{ "type": "press", "do": "play", "clip": "touch", "track": 1 }
```

### Triggers (`type`)

| `type` | When |
|---|---|
| `enter` | The pointer moves into the area. |
| `leave` | The pointer leaves the area. |
| `press` | The pointer button goes down inside the area. |
| `release` | The pointer button goes up after a `press` on this interaction. |
| `drag` | Every frame while the button is held after a `press` on this interaction. |

An interaction owns a press from the moment the button goes down on its area until the button is released. The
same happens when the pointer enters the area while the button is held. No other interaction starts meanwhile.
`enter` and `leave` do not depend on ownership. Under `drag`, every action except `follow` runs once, after the hold
delay.

### Common action fields

| Key | Meaning |
|---|---|
| `do` | The action kind (see below). |
| `lock` | `true` blocks every other interaction until the action has finished. Default `false`. |

An action has finished when its longest clip has ended, `alongside` clips included.

## Actions (`do`)

### `play`

Plays an animation.

```json
{ "type": "press", "do": "play", "clip": "touch", "track": 1,
  "loop": false, "mix": 0.2,
  "alongside": ["touch_extra"],
  "queue": { "do": "play", "clip": "touch_end", "track": 1 },
  "releaseAfter": true }
```

| Key | Required | Meaning |
|---|---|---|
| `clip` | yes | Animation name. A name the skeleton lacks makes the action a no-op. |
| `track` | no | Track number. Default `0`. |
| `loop` | no | Repeat the animation. Default `false`. |
| `mix` | no | Crossfade time in seconds. Default is `defaultMix`. |
| `alongside` | no | Animations started at the same time. They use the same track settings, unless written as full `play` objects. |
| `queue` | no | An action started after this one finishes. |
| `outroMix` | no | Crossfade seconds when another animation replaces this one and gives no `mix`. |
| `releaseAfter` | no | `true` fades the track back to the setup pose at the end. Only for non-looping clips on tracks above `0`. |

### `sound`

Plays an audio file. Optional everywhere: an event without a `sound` is silent.

```json
{ "type": "press", "do": "sound", "file": "sounds/pat.wav", "audioType": "voice", "volume": 0.8, "delay": 0.5 }
```

| Key | Required | Meaning |
|---|---|---|
| `file` | yes | Path relative to the interaction file. Absolute paths and `..` are rejected. |
| `audioType` | no | `id` of an entry in the top-level `audioTypes`. An unknown id is ignored with a warning. |
| `volume` | no | `0` to `1`, multiplied with the volume of the audio type. Default `1`. |
| `loop` | no | `true`, or an object (below). Repeats until the wallpaper changes. A looping file that is already playing does not start again. Default `false`. |
| `delay` | no | Seconds after the action starts before the sound begins. Default `0`. |

`loop` as an object sets the repeated part. All times are seconds of the file and default to `0`:

```json
"loop": { "start": 0, "end": 0, "offset": 0, "transition": 0.2 }
```

| Key | Meaning |
|---|---|
| `start` | Where the sound jumps back to. |
| `end` | Where the repeated part ends; `0` is the end of the file. |
| `offset` | Where the first play begins. |
| `transition` | Cross-fade length. The next round fades in as the current one fades out, ending at `end`. `0` jumps without fading. |

The format fixes no kinds of sound. The file defines them in `audioTypes`:

```json
"audioTypes": [ { "id": "music", "title": "Music", "volume": 0.5, "enabled": true } ]
```

| Key | Required | Meaning |
|---|---|---|
| `id` | yes | Name that sounds refer to. |
| `title` | no | Label in the settings. Default is the `id`. |
| `volume` | no | Starting volume, `0` to `1`. Default `1`. |
| `enabled` | no | Whether it starts switched on. Default `true`. |

The sound settings show one switch and one volume for each audio type of the active wallpaper. They are
remembered by `id`. A sound without an `audioType` always plays at its own volume.

Sounds play on the desktop only, and once for all displays. Previews, thumbnails and the lock screen are silent.
Sounds pause with the wallpaper and stop when it changes. Sounds in `start` begin even when the library chose
another animation.

### `follow`

Moves a bone toward the pointer. Use it with the `drag` trigger.

```json
{ "type": "drag", "do": "follow", "bone": "head", "mode": "relative",
  "min": [-1, -1], "max": [1, 1],
  "speed": 0.2, "returnSpeed": 0.1,
  "origin": [0, 0], "centerOffset": [0, 0] }
```

| Key | Required | Meaning |
|---|---|---|
| `bone` | yes | Bone to move. |
| `mode` | no | `relative`: the bone moves by how far the pointer travelled since the press. `absolute`: the bone goes to the pointer. Default `relative`. |
| `min`, `max` | no | Limits of the bone's local position, in units of 100. |
| `speed` | no | Follow speed per frame at 60 fps, `0` to `1`. Default `0.2`. |
| `returnSpeed` | no | Speed of the return to `origin` after release. Default `speed`. |
| `origin` | no | Resting local position, in units of 100. Default `[0, 0]`. |
| `centerOffset` | no | Offset added to the target in `relative` mode, in units of 100. Default `[0, 0]`. |

### `cycle`

Runs the next item of a list on each call and wraps around.

```json
{ "type": "press", "do": "cycle", "lock": true,
  "items": [
    { "do": "play", "clip": "line_1", "track": 1, "alongside": ["line_1_extra"] },
    { "do": "play", "clip": "line_2", "track": 1, "alongside": ["line_2_extra"] }
  ] }
```

Each entry of `items` is one action without `type`. It can also be an array of actions that run together, such as
an animation and two voice lines.

The position is remembered per `cycle` while the character is shown. Cycles with the same `group` share one
position, so several areas can step through one list of lines:

```json
{ "type": "press", "do": "cycle", "group": "talk", "lock": true, "items": [ ... ] }
```

## Start actions

`start` is a list of actions without `type`. Without it, the character plays the animation chosen in the library,
looping on track 0.

```json
"start": [
  { "do": "play", "clip": "intro", "track": 0,
    "queue": { "do": "play", "clip": "idle", "track": 0, "loop": true } }
]
```

## Complete example

```json
{
  "format": "stillwater-bone-interaction",
  "version": 1,
  "scene": {
    "camera": { "centerX": 0, "centerY": 0, "height": 1440 },
    "aspectScale": { "wide": 1.0, "narrow": 1.15 }
  },
  "targetBone": "head",
  "start": [
    { "do": "play", "clip": "intro", "track": 0,
      "queue": { "do": "play", "clip": "idle", "track": 0, "loop": true } }
  ],
  "interactions": [
    { "id": "head", "holdDelay": 0.1,
      "area": { "polygon": [[-60, -40], [60, -40], [60, 40], [-60, 40]], "depth": 3 },
      "events": [
        { "type": "press",   "do": "play",   "clip": "touch", "track": 1 },
        { "type": "press",   "do": "sound",  "file": "sounds/pat.wav", "volume": 0.8 },
        { "type": "drag",    "do": "follow", "bone": "head", "mode": "relative",
          "min": [-1, -1], "max": [1, 1], "speed": 0.2, "returnSpeed": 0.1 },
        { "type": "release", "do": "play",   "clip": "touch_end", "track": 1, "releaseAfter": true }
      ] },
    { "id": "body",
      "area": { "polygon": [[-90, 40], [90, 40], [90, 300], [-90, 300]], "depth": 1 },
      "events": [
        { "type": "press", "do": "cycle", "group": "talk", "lock": true,
          "items": [
            { "do": "play", "clip": "line_1", "track": 1, "alongside": ["line_1_extra"] },
            { "do": "play", "clip": "line_2", "track": 1, "alongside": ["line_2_extra"] }
          ] }
      ] },
    { "id": "eyes",
      "events": [
        { "type": "drag", "do": "follow", "bone": "gaze", "mode": "absolute",
          "min": [-1, -1], "max": [1, 1], "speed": 0.3 }
      ] }
  ]
}
```

## Validation

The loader rejects the file when `format` or `version` is wrong, the JSON is invalid, or a required key is
missing. It skips an interaction or event with a warning when it is otherwise unusable:

- a polygon with fewer than three points,
- a `play` or `follow` that names an animation or bone the skeleton lacks (checked when the character loads;
  the action then does nothing),
- a `sound` whose file is missing or whose path escapes the folder,
- an unknown `type` or `do`.

## Open points

- Mouse buttons and modifier keys are not distinguished yet.
- `lock` accepts only `true` and `false`. A duration in seconds may be added.
- A voice line's start inside a longer animation is set only through `delay`.
  A converter can take the times from the event keys of a Spine skeleton.
