# Welsh Fencing & Stone Walls 1.0.0.0

[Illustrated player guide](docs/Welsh-Fencing-Player-Guide.pdf) · [Derwen Modding downloads](https://github.com/MX5Marc/Derwen-Modding-Downloads/releases)

**Farming Simulator 25 · PC**

Follow the contours of a hillside with a Welsh dry stone wall, or put up a three-rail timber fence around a pasture. Build a new boundary from scratch or start with a run that already needs a little work.

### Two ways to build

- **Use Construction.** Open **Decoration → Fences** and select **Welsh Post and Rail** or **Welsh Stone Walls**. Switch segment type to choose a condition, a 5.6 m metal field gate or a 2.2 m wooden step stile.
- **Work on the ground.** Buy the survey reel and fencing mallet. Set pegs on your land and follow the string with the Derwen DP 200 post driver. Bring a pallet of post sets for timber or a trailer of ordinary stones for a wall. Use the mallet for stonework, tight corners and the last stretch of a timber run.

The reel snaps to exposed fence and wall ends. Mark a crossing and bring the matching gate or stile kit to fit it. Press **F1** to see the controls for the tool in your hand.

### Look after the boundary

Each section ages separately. Inspect it with the mallet, brace failing timber or repair damage with posts or stones. You can dismantle one section at a time, recover materials and lift gates and stiles for reuse.

**Optional collision damage in single-player** — Enable **Traffic Courtesy** and choose a **Minimum Accident Speed** in Game Settings. A light impact can sag the rails or dip the stonework. A harder hit can break the fence or breach the wall. Pull the whole vehicle and its attachments clear to see the damage. Ageing and repairs work without Traffic Courtesy.

### Install

Download **`FS25_DM_WelshFencing.zip`** from **Assets**. Keep it zipped in `Documents/My Games/FarmingSimulator2025/mods` and enable **Welsh Fencing & Stone Walls** when you load your save. The ZIP includes both types of boundary and all the tools.

Keep the guide outside your mods folder. The four-page **`Welsh-Fencing-Player-Guide.pdf`** covers equipment, controls, gate placement, repairs and collision damage.

*Derwen Modding*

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

The release ZIP uses fixed timestamps and compression. A Git export can have a different archive checksum even when all 75 game files match.

| Download | SHA-256 |
| --- | --- |
| `FS25_DM_WelshFencing.zip` | `15f655b67f844fce8484c9f7d6103def3ec9f2770ffc876b3743c097b6092f30` |
| `Welsh-Fencing-Player-Guide.pdf` | `9aaf56843ea679aa84298308b3132188a866b2705b453a58d2ddb6e933b10231` |
