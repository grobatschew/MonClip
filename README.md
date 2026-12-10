# MonClip

Warns when your next Auto Shot is late:

- `CLIPPED!  Aimed Shot  +0.42s` (one of your shots)
- `DELAYED  Movement  +0.60s`
- `DELAYED  Range / LoS  +1.20s` (too far, too close or line of sight broken)

Hunters only. English client. Needs SuperWoW or Quiver (see Modes).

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
| `/mclip debug` | Print cast events and timings |

## How it decides

An Auto Shot is due one weapon speed after the previous one. If it arrives late, a
shot spell that ran into the last 0.5 s of that cycle takes its share. The rest goes
to range or movement, whichever was seen more while the shot was due.

Line of sight, range and facing: when Auto Shot stops on its own because the game reports
"Target not in line of sight", "Out of range" or a facing error, the shot time is kept. When you
start shooting again, the whole time since the last shot counts as lost (`DELAYED  Range / LoS  +3.55s`). The game reports a stop out of range as just "Interrupted": MonClip counts that as `Range / LoS`: out of range and line of sight give the same message, so they are one cause. `/mclip debug` prints every error text it sees.
A stop without such an error (you toggled it off, the target died) starts afresh,
and so does a gap longer than 15 s.

Range warnings need Auto Shot on an action bar. Other causes (facing, line of sight)
are not reported. Stopping Auto Shot or losing the target starts afresh.

## MonTalKombat link (0.3.0)

When MonTalKombat is installed, every late Auto Shot (0.02 s or more, whatever the warning
minimum is) is also passed to it: the delay, and whether a shot spell, range, movement or an
unknown cause explains it. MonTalKombat stores these with the fight and shows, per ability in
its analysis window, how much Auto Shot time that ability cost. For its live log it also reports, once per late Auto Shot that reaches the warning minimum, the whole time lost since the previous Auto Shot and the causes.

## For MonTalKombat (0.5.1)

MonClip tells MonTalKombat which source measures your shots (SuperWoW, Quiver, or none, also none when Quiver's
Auto Shot Timer module is off). MonTalKombat saves it with each fight: fights with a source show 0.00s where you did
not clip, fights without one show "-". In Quiver mode delays under 0.05 s are not passed on (detection noise), and an
unexplained delay without a map position (dungeons, raids) is called "Movement / unknown".
