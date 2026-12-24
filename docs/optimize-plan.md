# ReplayFocus: cleanup and optimization plan

Target: `replay_focus/replayfocus.lua` (the repo). The top-level `data/script/replayfocus.lua` is the released
`main` (v1.0.0).

## Status (read from the code, 2026-12-24)

Plan steps:
- **Done:** 1 (`REPLAY_FOCUS`: a reload replaces the running copy), 6 (`prevNext` gives Mod Loading back as it was;
  replays of 100 frames or less start at 0 and play whole, their range grows back in a longer one).
- **Partly:** 2 (closing removes the hooks and gives back `memsize`; `smc` stays as Auto SMC last set it).
- **Solved differently:** 3 (the cache is turned on with no replay playing, or right before reopening one, and stays on
  after close: switching it under a playing replay breaks that replay). 5 (F1 toggles every joopez script's window, on
  purpose, not swallowed).
- **Open:** 4 (two `get_world_state()` a frame), 7, 8 (at the next release).
- **Atmo Play** (user, 2026-12-24): its props need the cache off, Focus and Cut need it on. While it runs (`ATMOPLAY`) both are
  blocked (one line stands in for their rows) and the cache is left to Atmo Play, which turns it off for mods with props. Dropped:
  forcing the cache off and reopening cached replays (more code), neither script starting beside the other (loses Mod
  Loading, Default Textures, Auto SMC).
- **Multiplayer** (user, 2026-12-24): rooms have no replay cache, Focus and Cut are blocked the same way (`game_type` not 0;
  a saved online fight watched in single player is 0).

## Findings (read from the code, 2026-11-26)

Cleanup:
1. **Loading again** adds a second window and leaves the first on screen: no instance table, no
   `remove_hooks` at start (the hooks are replaced by their set name, the old window isn't).
2. **Closing the window** only removes the hooks. What the script changed stays changed:
   - `replaycache`: forced to 2 on load, flipped 0 / 2 by the mod reload trick (`prevNext`);
   - `smc`: left as Auto SMC last set it;
   - textures set by Default Textures (can't be put back: noted, not planned).
   The temp replay (`replay/my replays/replayfocus-tmp.rpl`) stays; scripts can't delete files, it's
   overwritten each time: fine.
3. **Forcing replaycache 2 on load** overrides the player and Atmo Play, which turns the cache off while a mod
   with props is loaded (saved replays opened cached show props frozen). Focus needs a cache: without one
   `rewind_replay_to_frame` does nothing (measured, memory `toribash-mod-gamerule-path`).
4. **F1** is also MGE's hide / show key: one press toggles both windows. Only `key_up` is handled; the game
   acts on releases too (memory `toribash-key-up`).

Performance:
5. `enter_frame` (every physics frame) calls `get_world_state()` twice; once is enough, and none is needed while
   Focus and Auto SMC are off.

Bugs:
6. `prevNext` sets `autoModLoading = true` after the reload trick, even if the toggle was turned off meanwhile.
7. Replays shorter than `minRange` (100 frames): `game_frame - minRange` is negative, so the start frame and the
   rewind target can be negative.
8. `open_replay(tmp, 2)`: cache 2 crashed the game once in the Atmo Play probes (a later run didn't). Watch it.

## Plan

1. **One instance:** a global `REPLAY_FOCUS = { quit = ... }`; on load `remove_hooks` and `pcall` the old
   instance's quit (or show its window instead: decide).
2. **quit()**, from the window's close and a reload: remove the hooks, give back `replaycache` (the player's
   value, saved before the first change) and `smc` (if Auto SMC changed it), kill the window, one chat line.
3. **replaycache:** not touched on load. Set to 2 only while Focus is on and a replay plays; given back when
   Focus is turned off and on quit. With a cache of 0 set by someone else (Atmo Play's prop mods), say once that
   Focus can't rewind instead of overriding it.
4. **enter_frame:** one `get_world_state()`; return at once when Focus and Auto SMC are off.
5. **F1:** another key, or leave F1 to MGE while it runs (`MGE.running`): decide. Swallow `key_down` too.
6. Fix 6 (restore the toggle's value) and 7 (start frame at least 0).
7. Optional: keep the toggles and the window position in `replayfocus.cfg`.
8. Then copy the result over the top-level `replayfocus.lua` (or drop that copy): ask.

Checks: `luac5.1 -p`; a scratchpad harness stubbing the engine calls it uses (`get_world_state`, `get_option` /
`set_option`, `runCmd`, `rewind_replay_to_frame`, minimal `TBMenu` / `UIElement`) for load twice, quit and what
comes back; in game: `/ls` twice (one window), close (replaycache back), Focus still rewinds, MGE's F1.

## Open

- MGE turns the cache off for mods with props too; Replay Focus doesn't look for MGE.
