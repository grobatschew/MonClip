# MonClip

Warns when your next Auto Shot is late:

- `CLIPPED!  Aimed Shot  +0.42s` (one of your shots)
- `DELAYED  Movement  +0.60s`
- `DELAYED  Range / LoS  +1.20s` (too far, too close or line of sight broken)

Hunters only. English client. Needs SuperWoW or Quiver (see Modes).

Created and tested on the Kronos V realm with the 1.12 client.

## Modes

MonClip picks one at login and tells you in chat which (`/mclip status` repeats it).

| | SuperWoW found | Only Quiver found |
| --- | --- | --- |
| Auto Shot timing | SuperWoW cast events | Quiver's Auto Shot timer, read every frame |
| Aimed / Multi / Steady Shot | exact start and end | `SPELLCAST_*` events |
| Instant shots (Arcane, stings ...) | exact | seen in the combat log, so named when they land, and can be missed |
| Movement | anywhere | outdoors only (no map position in dungeons and raids) |
| Range, line of sight, facing | same | same |

With Quiver only, its Auto Shot Timer module must stay switched on (the bar itself can be
hidden). Delays are only as accurate as Quiver's own detection. With neither, MonClip says so
and does nothing.

## Commands

| Command | Effect |
| --- | --- |
| `/mclip test` | Show a sample warning |
| `/mclip unlock` / `lock` | Move the message |
| `/mclip reset` | Default position |
| `/mclip min 0.2` | Smallest delay worth a warning (default 0.1) |
| `/mclip chat` | Also print warnings to chat |
| `/mclip sound` | Also play a sound |
| `/mclip movement` | Movement warnings on/off (default on) |
| `/mclip range` | Range warnings on/off (default on) |
| `/mclip status` | Show which mode is running and what is reduced |
| `/mclip debug` | Print cast events, error texts and timings |

`/monclip` works too.

## How it decides

An Auto Shot is due one weapon speed after the previous one. If it arrives late, the latest
shot spell is blamed for the part up to 0.5 s after that spell ended (a spell that ended more
than 0.5 s before the shot was due costs nothing). The rest goes to range or movement,
whichever was seen more from 0.5 s before the shot was due until it left. If neither was seen,
the rest is not shown on screen (it is still passed to MonTalKombat as unknown).

The range check while shooting needs Auto Shot on an action bar.

When Auto Shot stops on its own because the game reports "Target not in line of sight", "Out of
range" or a facing error, the shot time is kept. When you start shooting again, the whole time
since the last shot counts as lost (`DELAYED  Range / LoS  +3.55s` or `DELAYED  Facing  +1.10s`).
The game reports a stop out of range as just "Interrupted", and out of range and line of sight
give the same message, so MonClip counts both as one cause, `Range / LoS`. `/mclip debug` prints
every error text it sees.

A stop without such an error (you toggled it off, the target died) starts afresh, and so does a
gap of more than 15 s after a shot was due.

## MonTalKombat

When MonTalKombat is installed, MonClip passes it:

- every late Auto Shot of 0.02 s or more, whatever the warning minimum is: the delay and its
  cause (shot spell, range, facing, movement or unknown). MonTalKombat stores these with the
  fight and shows, per ability in its analysis window, how much Auto Shot time that ability cost.
- once per late Auto Shot that reaches the warning minimum, the whole time lost since the
  previous Auto Shot and its causes, for MonTalKombat's live log.
- at login, which source measures your shots: SuperWoW, Quiver, or none (also none when
  Quiver's Auto Shot Timer module is off). Fights with a source show 0.00s where you did not
  clip, fights without one show "-".

In Quiver mode, delays under 0.05 s are not passed on (detection noise), and an unexplained
delay without a map position (dungeons, raids) is called "Movement / unknown".

## Author

Xermon of KronosV

The code and this README were created by Claude, Anthropic's AI assistant.
