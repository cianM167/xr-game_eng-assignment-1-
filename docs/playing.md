# Playing

How to set the game up, play with it, and fix it when it doesn't hear you properly.

- [First time on the Quest 2](#first-time-on-the-quest-2)
- [Reading the highway](#reading-the-highway)
- [Calibrate the timing](#calibrate-the-timing)
- [Placing the highway](#placing-the-highway)
- [Practising](#practising)
- [Adding songs](#adding-songs)
- [When something is wrong](#when-something-is-wrong)

## First time on the Quest 2

1. Install the app ([development.md](development.md#build-for-the-quest-2)). It's under "Unknown Sources".
2. Allow the microphone when it asks.
3. Poke **Tuner** and pluck each string. This also shows that the game hears you.
4. Poke **Calibrate timing**. Don't skip this one: without it, notes you play on time can count as missed.
5. [Place the highway](#placing-the-highway).
6. Pick a song on the right and poke **Play**.

You press buttons by poking them with a fingertip. The menus hide while you play and come back when you pause.

## Reading the highway

Notes come towards you. Play each one when it reaches the board at the front.

- **Line and colour** = string. Low to high: purple, green, orange, blue, yellow, red.
- **Position and number** = fret. A bar across the hand position is an open string.
- **Tail** = keep holding. A slanted tail is a slide.

Letters after the fret number:

| Mark | Technique | Mark | Technique |
|---|---|---|---|
| `H` / `P` | hammer-on / pull-off | `o` | natural harmonic |
| `T` | tap | `PH` | pinch harmonic |
| `PM` | palm mute | `tr` | tremolo picking |
| `x` | muted string | `~` | vibrato |
| `/` | slide | | |

If the strings look upside down to you, use **Low string: top/bottom**.

### Bends

![A bend being held in tune](images/bend.png)

- The arrow on the note says how far to bend: **½** is one fret, **full** is two, **1½** is three.
- The tail climbs where the pitch should climb, and comes back down for a release.
- While you play it, a gauge appears next to the note. The white bar is where the pitch should be now;
  the square is where yours is. Get the square onto the bar. Green is in tune, yellow isn't.
- Afterwards it says "bend in tune", "bent too far", or how many cents flat or sharp you were
  (100 cents = one fret).

The note counts as hit even if the bend is off. The gauge is there to help you get it right.
**Exercise: Bends** plays each note plain first and then bent.

### What the feedback means

![A wrong note](images/wrong-note.png)

| You see | Meaning |
|---|---|
| green, "good" | right note, within 50 ms |
| yellow, "early" / "late" | right note, up to 150 ms off |
| red, "heard F3" or "wrong chord" | it heard you, but something else |
| grey, "missed" | it heard no new note |

The row of squares is your last ten notes.

## Calibrate the timing

Sound takes time to leave the speaker, reach the microphone and be recognised. The game has to know
how much, or everything you play looks late.

**With speakers** (including the headset's own): turn the volume up, stay quiet, and press
**Calibrate timing**. It plays 12 clicks and listens for them. Seven have to agree; otherwise nothing
changes and it tells you why.

**With headphones** the microphone can't hear the clicks. Play an exercise instead and then use
**Latency from playing** (`C` on the keyboard). It needs at least 8 recognised notes.

Do it again after changing headphones, speakers or microphone. If you never calibrate, the game sets
the timing itself after your first full song, if your playing fits one delay clearly enough. Later it
only suggests recalibrating.

## Placing the highway

| Mode | Good for | How |
|---|---|---|
| **Fixed place** | the most reliable | hangs in the room where you put it |
| **Controller** | highway on the neck | one controller strapped to the headstock |
| **Hands** | trying it out | follows your fretting hand, roughly |

### Fixed place

![Placing the highway](images/placing.png)

- Pinch anywhere and drag to move it.
- Pinch a yellow corner to stretch it.
- Pinch with both hands and pull apart to make it bigger, or turn it.
- **Size** steps through ready-made sizes.

Poke **Done placing** when it's right. It's remembered for next time.

### On the neck

1. Set **Neck** to your guitar's scale length (25.5 in for most Fender-style guitars, 24.75 in for most
   Gibson-style ones).
2. Poke **Match neck**.
3. Rest your fingertip on the nut until it's accepted, then on the 12th fret.

With hands, the Quest 2 often can't see your fretting hand behind the neck, so the highway drifts.
Strapping a controller to the headstock avoids that: match by pointing with the *other* controller (the
dot at its front is the fingertip, the trigger pinches). Turn off automatic switching between hands and
controllers in the headset's settings first.

## Practising

- **Slower / Faster**: 40% to 120%, without changing the pitch.
- **Previous / Next part** with **Loop**: repeat one section.
- **Level**: Easy and Medium leave out notes, keeping those on the beat.
- **Metronome** and **Autoplay** (watch it being played).

At the end you get your score, the notes you miss most and the section to practise next. Best scores
only count for a whole song at full speed or faster.

Keyboard, on a monitor:

| Key | | Key | |
|---|---|---|---|
| `Space` | play / pause | `M` | metronome |
| `R` | restart | `D` | difficulty |
| `Up` `Down` `Enter` | choose song, play it | `T` | tuner |
| `-` `=` | slower, faster | `F` | flip strings |
| `,` `.` | previous, next section | `A` | autoplay |
| `L` | loop | `I` | next audio input |
| `[` `]` | latency down, up | `C` | latency from playing |

## Adding songs

Songs are folders in [OpenSongChart](https://github.com/mikeoliphant/OpenSongChart) format. Rocksmith
2014 songs you own can be converted with [ChartConverter](https://github.com/mikeoliphant/ChartConverter).

1. Desktop: press **Open songs folder** in the menu and copy them in.
2. Headset: start the app once, connect USB, then run `guitar-learning/push_songs.sh`. It copies the
   desktop folder.
3. Press **Refresh songs**.

Lead, rhythm and bass parts appear as separate entries. Don't commit songs to the repository.

## When something is wrong

| Problem | Try |
|---|---|
| Nothing is heard | Check the level bar in the status text; **Next input device**; microphone permission in the headset's settings |
| Right notes count as late or missed | **Calibrate timing** |
| Notes appear that you didn't play | The microphone hears the song. Use headphones or turn the song down |
| Wrong notes although you play it right | **Tuner**, and check the tuning shown for the song: many aren't E standard |
| Chords are missed | Let them ring and strum all the strings; keep the microphone close to the amp |
| An unplugged electric guitar isn't heard well | Play through an amp, or sit closer to the microphone |
| Calibration hears too few clicks | Volume up, headphones out, quiet room |
| Highway drifts from the neck | Use a strapped controller or **Fixed place** |
| A copied song isn't listed | **Refresh songs**; the folder needs a `song.json` |

Every song you finish writes `last_run.csv`, with what the game expected and heard for each note. See
[development.md](development.md#looking-into-missed-notes).
