# Cut: the focus range into a new replay

Status: built into replayfocus.lua (v1.1.0); user's cuts work in game (sewer_parkour, test2 / Atmo Play); offline checks pass.

## Replay format (measured on 816 local replays, 2026-12-21)

- **Header** until the first `FRAME`: `#` comments (`#SCORE`, `#WIN`, `#RESULT`, `#FFARULES`, ...), `VERSION`, `FIGHTNAME` /
  legacy `FIGHT`, `BOUT p`, `AUTHOR`, `ENGAGE p` (spawn), `XLIMBS`, `NEWGAME n;<matchframes> ...` (first number after
  `;` is matchframes: 500, 2000, 350), `WORLD_SHADER`, old `ITEM` / `BODCOL` / `GRADCOL*`.
- **Frames**: `FRAME n; s s s s` (4 numbers, the score fields), then lines `KEYWORD index; data` until the next `FRAME`.
  Frames are the recorded points only (turns, edit steps, MP sync), not every frame. Usually increasing; one autosave
  jumps back to `FRAME 0` partway (a restart). Some replays start at `FRAME 1` or `10`.
- **Changes only:** `JOINT p; j s j s ...` and `XJOINT p` (extra joints, 20+) list changed joints only (a bot may list all
  20). So a cut's first frame needs every joint changed so far. Joints never changed are at the default in both replays:
  no default value is needed (RplManager wrote 4 for them).
- **Bodies per player, only at some frames:** `POS` (21 x 3), `QAT` (21 x 4, w x y z), `LINVEL`, `ANGVEL`; extra bodies
  `XPOS` / `XQAT` / `XLINVEL` / `XANGVEL` (all extra bodies in index order). A frame often writes them for some players
  only: 47% of frames have every player's; 136 replays have none after frame 0 (uke often only at frame 0). A frame can
  write `QAT` / `LINVEL` / `ANGVEL` without `POS`.
- **Other per-frame lines:** `GRIP p; l r` (full pair), `CRUSH p` / `XCRUSH` / `FRACT` (joints gone or broken: not
  cumulative, union them), `EOBJ id` (objects; also old `EPOS` / `EQAT` / `ELINVEL` / `EANGVEL`), `EMOTE p;text`.
- **Trailer:** `CAM <frame>; ...` camera keys, indexed by frame (renumber on a cut); `#ENDFRAME n` in some.
- **Integrity check:** `open_replay(file, cache, threshold, velThreshold)` fires `replay_integrity_fail` when playback
  drifts from the recorded bodies.

## Old tools

- **Toribash-RplManager** (C#, github zJoopez): copies the header, starts at the first `FRAME` at or after the start,
  writes full `JOINT` / `GRIP` for 4 players there, renumbers. Flaws: 4 players x 20 joints hardcoded, unchanged joints
  written as 4; `Contains("JOINT ")` also hits `XJOINT` / `TEXJOINT`; reading stops at the first empty line; start
  snaps forward (skips the chosen frame); no `CRUSH` / `FRACT` (gone limbs come back), no objects, no camera keys;
  matchframes kept (the cut plays on past its end); bodies taken from that frame even when a player has none there;
  `GRIP p; 2 2` written for 4 players at the end.
- **clone_parser**: records clones live (`enter_frame` + `get_body_info`) into its own `CLONE*` lines; `MergeReplays`
  writes `FRAME n; 0 0 0 0`. Useful only as the live-capture idea (`MatrixToQat`).

## Design

Cut starts exactly at the focus start S, from the replay Focus has open and cached:
1. `savereplay <tmp>` writes the watched replay whole to `replay/my replays/<tmp>.rpl` at once; read it (`Files.Open`).
2. Cached rewinds to S-1 and S (read a few draws after each): every player's body pos and rot (matrix as is, w x y z)
   and moving objects' too. Velocities from those: linear = (pos S - pos S-1) / 0.006; angular = 2 vec(dq) /
   (w(dq) 0.006), dq = q S x conj(q S-1) (world). Extra bodies (21+) into `X*`. The file's own lines are used where its
   frame at S has them; statics keep their last line.
3. Cut (`RplCut` in replayfocus.lua, pure Lua): header with matchframes = length; first frame: gone joints (union of
   `CRUSH` / `FRACT`), joints so far (changes merged; a new dismemberment relaxes the player's joints), grips (changes
   merged per hand), objects (see Objects), bodies, camera key in effect. Later frames and camera keys renumbered,
   copied unchanged. Refuses replays whose frames go back.
4. Objects as in the section Objects; `FIGHTNAME` = the file's name; write `replay/my replays/focus_<S>-<E>_<time>.rpl`.

Offline: all local replays, 5 cuts each, file-only and exact-start modes: 7,906 cuts, the cut's joint / grip / gone /
object state equals the original's at every cut frame, body lines unchanged, frames below the length. 23 MB replay
(73,837 lines): read 0.17 s, parse 0.13 s, cut 0.04 s, join 0.07 s (plain Lua 5.1).

## Measured in game (probe 1, 5.78, 2026-12-21)

Three cuts (classic with gone joint + grips; modmaker extra limbs; 4 players with objects), live and file starts.
- `savereplay <n>` while watching writes `replay/my replays/<n>.rpl` at once, the whole replay even from frame 200.
- After a cached `rewind_replay_to_frame(N)`, `get_body_info` pos and rot match the file's `POS` / `QAT` at `FRAME N`
  within 0.000001 (matrix read as is: m[row][col] = r[row*4+col], quaternion w x y z). `get_body_linear_vel` /
  `get_body_angular_vel` don't match `LINVEL` / `ANGVEL` (off by 1-60): likely not restored by the cache.
- A cut's first-frame bodies are applied (offset 0 at cut frame 0), and later `POS` frames reset a player (offset 0
  again). matchframes = length works (`game_frame` = length).
- Cut bodies drift between the file's body frames (0.15-0.68 here; live starts had stale velocities), and a player the
  file never writes again keeps drifting (modmaker case: uke 25.8 off at the end). Even exact file data drifts
  0.003-0.05 within 10 frames (hidden physics state).
- (Probe 1's "joint states off" was its sampling: see probe 2.)
- Integrity check (0.05, 0.5) fails on originals too (21, 35): no use for judging cuts.
- Heavy: each cached `open_replay` simulates the whole replay in one go (~30 of them: freezes). Cut needs none.

## Measured in game (probe 2, classic replay, 2026-12-21)

- A cached rewind restores body pos / rot only: joint states and velocities read after it are stale. Played normally,
  `get_joint_info` and `get_body_linear_vel` match the file exactly.
- Read after a draw: in the same call as `rewind_replay_to_frame` the bodies are still the old ones (2.08 off), 3 draws
  later exact (normal playback = cached rewind, 0.000000).
- The cut's carried joints work from frame 0 (played normally, 0 off in all 4 start variants).
- **Baked cut** (every player's `POS` / `QAT` / `LINVEL` / `ANGVEL` at every frame, from the cache): 0.0000 off over 40
  frames, with velocities from positions or zero. The game sets the bodies from `POS` every frame. ~7 KB per frame for 2
  players (299 KB for 41 frames).

## Measured in game (probe 3, played normally, 2026-12-21)

- **File-only cuts are exact** where the start frame has every player's bodies and nothing unusual is going on:
  lenshu3ng fight from 120 (120 frames) and boxshu fight from 200 (150 frames): 0.0000 offset at every frame, joints and
  grips equal. (The cut's last frame: joints relax as its game ends.)
- Classic balancehammer from 112 (gone joint at 110, grip released at 111): one player's 20 joint states differ from the
  file's JOINT lines from the start until original frame 181 (no JOINT line there; the score fields change and
  `CRUSH 1; 4` comes), bodies drift up to 1.01, reset at frames the file writes them. Something the game does itself
  (DQ relaxing a player? dismemberment?) changes joints without a line. Baking a lead-in wouldn't fix it.

## Measured in game (probe 4, classic replay played normally, 2026-12-21)

- **`GRIP p; left right` are changes:** 0 keeps the hand, 1 grips, 2 lets go (`get_grip_info` 0). Left = hand 12, right
  = hand 11. At 224 the game grips both where the last line is `0 1`; at 230 left only where it is `0 2`: only merging per
  hand matches. The cutter merges (the last line alone, as before, was wrong; RplManager's full pairs too).
- **A new dismemberment relaxes all the victim's joints, unwritten:** uke 3 3 ... at 109, all 4 at 110 (`CRUSH 1; 1`), no
  `JOINT 1` line; the cut's uke relaxed only at its own next dismemberment (181). The cutter relaxes a player's joints
  (0-19, and extra joints it knows) when a `CRUSH` / `XCRUSH` adds a joint, then later `JOINT` changes apply; the cut's
  first frame writes gone joints before the joint states.
- Joints need no start fill: only changed joints are written, the rest start at the game's start state in both
  (probe 3: 0 off). Hold all / relax all are written as full `JOINT` lines.

Offline after these: 3,965 cuts over 794 replays pass; the probe 4 readings (grips at 224 / 230, uke relaxed and tori's
joints at 112) match the cutter's state.

## Measured in game (probe 5, 2026-12-21)

- **Step time 0.006 s:** classic replay, (pos N - pos N-1) / LINVEL N = 0.006000 for every value (5th = 95th); with it
  LINVEL within 0.00012, ANGVEL within 0.0009 by 2 vec / w (world dq; angle-axis 1.6, 2 vec 2.4, body frame 89 off).
  Not a game rule (no such field): an engine constant. Online fight (lenshu3ng): same median, outliers where recorded
  frames correct the bodies (a step across a correction isn't a velocity; a cut's start is either a recorded frame,
  file lines used, or a plain step).
- **Cuts between recorded frames, bodies from the cache:** lenshu3ng from 135 and classic from 145 (after uke's
  dismemberment): 0.0000 offset at every frame, joints / gone joints / grips equal (relax rule confirmed). Classic from 240
  (left hand gripping since 183): grips equal (merge confirmed), bodies 0.002-0.016 off, reset at recorded frames (a
  holding hand re-grabs at a slightly different point).

## Measured in game (probe 6, sewer_parkour, 2026-12-22)

- `EOBJ id; pos(3) w x y z(4) sides(3) linear velocity(3) angular velocity(3) ...` (28 values; sides 0 unless set). Only
  moving objects (flag 0) are written, every recorded frame; statics (flag 8) never. EOBJ ids are the mod's minus 1.
- After a cached rewind `get_obj_pos` / `get_obj_rot` match `EOBJ` within 0.000004 / 0.000000 (rot list as r0.., read
  as is like bodies; transposed 1.41 off). Velocities from one frame's move: 1.8 linear / 7.2 angular off (less exact
  than bodies').
- Cut from 581 with a ball held since 440: objects carried from 580 put it 0.14 off at the start (settling to 0.015);
  objects from the game: 0.0000 at the start, at most 0.012 after, bodies 0.0003, grips equal. Cut now reads every
  object the file writes from the game at S-1 / S (place, turn, velocities; other fields as last written).

## Objects (user's tests with test files, probes 7-10, 2026-12-22)

- **Frame 0 applies an object line whole:** motion, sides, color, bounce, flag. Later lines apply motion and sides;
  color / bounce / flag recorded on them aren't played (test2.rpl: recorded green, played as the mod's see-through
  white; Atmo Play: not replayed). Old-format lines at frame 0 move objects too.
- **Old format** (e.g. `peak/pk chase w flash.rpl`, 5.52, VERSION 13): per recorded frame `EPOS 0;` (n x 3),
  `EQAT 0;` (n x 4, w x y z), `EANGVEL 0;`, `ELINVEL 0;`, all moving objects in id order, after the body lines, motion
  only. `savereplay` turns them into per-object `EOBJ` lines with zeros for sides / color / bounce / flag and changes
  nothing else (JOINT, GRIP, body lines, EMOTE identical). The zeros hide objects: at frame 0 never drawn; later zero
  size (cache off: vanish; cached: vibrate; after the last line they fall through things).
- **Cut:** a source whose every EOBJ line has zero sides and color, the same objects each frame (`oldObjectFormat`), is
  written back as old lines (`toOldObjectLines`, first frame from the game). Other sources keep EOBJ lines: first-frame
  color / bounce / flag from the original's frame-0 line, else the mod's (`startLooks`); zero sides / color filled from
  the mod on every line (`fullObjectLine`; mod file via `data/mod/<name>` or `find_mod`). User: sewer and test2 cuts
  show and move like the originals (A/B: state only 123 KB, fill all 192 KB, old format 161 KB all worked).
- **Statics:** a cached rewind doesn't put them back (test2, an Atmo Play replay: 55 of 207 first-frame statics off,
  worst 100,012, parked pool colliders; the player fell). The first frame keeps a static's last line (flag bit 8).
- Ruled out on the way: line endings (CRLF), the replay's VERSION, sides alone, `get_obj_color` (gives only a
  script-set color, 0 otherwise). Jointed objects (sewer: 12 `env_obj_joint`) behave once the zero lines are gone.
- Local replays: of 134 with EOBJ lines, 2 all-zero (re-saves), 131 VERSION 15 with real values; 42 use old lines.

## Open

- Game rules from the user: a dismemberment relaxes extra joints too (the cutter does); a fracture only takes control
  of the fractured joint (the cutter carries `FRACT` only). Unverified: whether a DQ relaxes joints (no line for it).
- Mods with unindented object fields aren't read for the fill.
- `savereplay` names the fight after the file and the Replays menu lists fight names: Cut sets `FIGHTNAME` to the
  cut's file name. Its working copy `replay/my replays/replayfocus-tmp.rpl` stays (scripts can't delete files).
- The older edited-replay reopen opens `<tmp>.rpl` from `replay/`, while `savereplay` writes `replay/my replays/`:
  unverified whether it finds it.
- Baking dropped: exact starts come from the cache (probe 5); full baking ~2 MB per 300 frames.

## UI

Decided (2026-12-21): automatic name `focus_<start>-<end>_<date>_<time>.rpl` in `replay/my replays/`, shown in a result
line; save only (the original stays open); replays only, greyed with "Watch a replay to cut it" otherwise.

```
┌──────────────────────────────────┐
│              ═══             [X] │
├──────────────────────────────────┤
│           ReplayFocus            │
│ Mod Loading                 [ ]  │
│ Set Default Textures        [ ]  │
│ Auto SMC                    [ ]  │
│ Focus                       [x]  │
│ Focus Frames: 150 - 330          │
│ Start   [=====o-----------]      │
│ Frames  [===o-------------]      │
│ [      Cut to new replay      ]  │  new
│ Saved focus_150-330.rpl          │  new: result line
│      F1 shows/hides window       │
│        script by joopez          │
└──────────────────────────────────┘
```
