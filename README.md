# Welsh Fencing & Stone Walls 1.0.0.1

[Illustrated player guide](docs/Welsh-Fencing-Player-Guide.pdf) · [Derwen Modding downloads](https://github.com/MX5Marc/Derwen-Modding-Downloads/releases)

**Mod for Farming Simulator** · FS25 · PC

Follow the contours of a hillside with a Welsh dry stone wall, or put up a three-rail timber fence around a pasture. Build a new boundary from scratch or start with a run that already needs a little work.

### Two ways to build

- **Use Construction.** Open **Decoration → Fences** and select **Welsh Post and Rail** or **Welsh Stone Walls**. Switch segment type to choose a condition, a 5.6 m metal field gate or a 2.2 m wooden step stile.
- **Work on the ground.** Buy the survey reel and fencing mallet. Set pegs on your land and follow the string with the Derwen DP 200 post driver. Bring a pallet of post sets for timber or a trailer of ordinary stones for a wall. Use the mallet for stonework, tight corners and the last stretch of a timber run.

The reel snaps to exposed fence and wall ends. Mark a crossing and bring the matching gate or stile kit to fit it. Press **F1** to see the controls for the tool in your hand.

### Look after the boundary

Each section ages separately. Inspect it with the mallet, brace failing timber or repair damage with posts or stones. You can dismantle one section at a time, recover materials and lift gates and stiles for reuse.

With a compatible **Freeform Pastures** build, stock can escape through damaged sections on an occupied paddock. Use the mallet in inspection mode and press the primary action while looking at a section to check for signs of an escape. A full repair removes that section's risk. Bracing still leaves a small risk.

**Optional collision damage in single-player** — Enable **Traffic Courtesy** and choose a **Minimum Accident Speed** in Game Settings. A light impact can sag the rails or dip the stonework. A harder hit can break the fence or breach the wall. Pull the whole vehicle and its attachments clear to see the damage. Ageing and repairs work without Traffic Courtesy.

### Install

Download **`FS25_DM_WelshFencing.zip`** from **Assets**. Keep it zipped in `Documents/My Games/FarmingSimulator2025/mods` and enable **Welsh Fencing & Stone Walls** when you load your save. The ZIP includes both types of boundary and all the tools.

Keep the guide outside your mods folder. The five-page **`Welsh-Fencing-Player-Guide.pdf`** covers equipment, controls, gate placement, repairs, collision damage and escaped livestock.

### Use and sharing

You can play, make private edits and share gameplay videos. Multiplayer use is welcome where supported. Please share the official download link. Get written permission before redistributing files, publishing edits, bundling the mod with a map or reusing scripts or assets. Third-party rights remain in place.

Read the [Derwen Modding Licence v1.0](LICENSE.txt) or see the end of `modDesc.xml` in the ZIP.

## Source and packaging

### Compatibility with earlier test saves

FS25 uses the ZIP name and the paths to the shop and placeable XML files when it saves a boundary, tool or vehicle. For a save created with the earlier test build, keep its original package. Start a fresh save with the release ZIP. Never enable both copies together. Renaming the ZIP alone cannot migrate the saved paths.

### Folder layout

Only `modDesc.xml` is at the root of the release ZIP.

| Folder | Contents |
| --- | --- |
| `objects/fences/` | Timber and stone catalogues, scenes and geometry |
| `objects/handTools/` | Survey reel, markers and fencing mallet |
| `objects/implements/` | DP 200 post driver |
| `objects/pallets/` | Post pallet, field gate and stile kits |
| `textures/` | Shared materials, mod icon, store images and HUD icons |
| `scripts/` | Surveying, construction, maintenance and impacts |
| `config/`, `l10n/`, `sounds/` | Fill types, translations and post driver audio |

XML asset paths start at the mod root. Scene texture and geometry paths start at the I3D file's directory. The wall scene uses `welshStoneWalls.i3d.shapes`.

### Export and check

The game files start at `modDesc.xml` in this directory. The archive rules exclude documentation, repository files and tests. To export the checked-out commit for local use, run the following from the repository root.

```sh
git archive --format=zip -o ../FS25_DM_WelshFencing.zip HEAD
python tests/check_package.py ../FS25_DM_WelshFencing.zip
```

The original 1.0.0.0 release ZIP used fixed timestamps and compression. The historical checksums below apply only to that release.

| Download | SHA-256 |
| --- | --- |
| `FS25_DM_WelshFencing.zip` | `fad58f6e76d54250e823a24b78d7bb8c6950dfe9bcda96763b53fb268c7dc3ef` |
| `Welsh-Fencing-Player-Guide.pdf` | `e858b29ede4a58f6ce155f938dbdc1b35b0e159e9f6e60dca1a0031398777c4d` |
