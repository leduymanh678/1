# KOBALT HUB + KOBALT SKIN CHANGER

Bộ công cụ Luau cho **KOBALT (Match) / DROPZONE** (universe `10769850944`, place `116409709288055`). Hai script độc lập, chạy chung một client không đụng nhau, không sửa file của game.

| File | Chức năng | Phím menu | Cursor key | Config |
|---|---|---|---|---|
| `KobaltHub.luau` | ESP / Chams / Item ESP / Vehicle ESP / Aim Assist / Trigger Bot / Colors | `RightCtrl` | `KobaltMenu` | `KobaltHub_config.json` |
| `KobaltSkinChanger.luau` | Skin Changer (cầm tay) + Skins on Ground Loot (đồng bộ với tay) | `RightShift` | `KobaltSkinChangerMenu` | `KobaltSkinChanger_config.json` |

---

## Cài đặt

1. Chạy trực tiếp bằng raw URL (không cần chép file), hoặc chép `KobaltHub.luau` / `KobaltSkinChanger.luau` vào executor workspace (`workspace/`) nếu muốn chạy local.
2. Dán lệnh loadstring vào executor trong game:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/leduymanh678/1/refs/heads/main/KobaltHub.luau", true))()
-- hoặc
loadstring(game:HttpGet("https://raw.githubusercontent.com/leduymanh678/1/refs/heads/main/KobaltSkinChanger.luau", true))()
```

3. Cả hai tự đăng ký `queue_on_teleport` để tự chạy lại sau mỗi lần teleport (lobby <-> match) — chạy từ file local hay từ raw URL GitHub đều được: khi không thấy file local, script tự xếp lại lệnh `loadstring(game:HttpGet(url))()` vào hàng đợi teleport. Chạy lại script bằng cùng lệnh sẽ tự dọn bản cũ trước khi nạp bản mới.
4. Mở menu trực tiếp trong game bằng phím tắt; kéo thanh tiêu đề để dời menu, kéo slider để chỉnh.
5. Config tự lưu trong executor workspace dưới dạng JSON.

---

## 1. KobaltHub — ESP, Chams, Aim Assist, Trigger Bot

### Visuals
- **ESP Master** + bật/tắt từng thành phần: Boxes, Health Bars, Skeleton, Names, Distance, Tracers, Head Dot.
- **Visibility Check**: xanh = lộ diện (exposed), đỏ = bị che (occluded).
- **Team Check**, **Max Distance (m)** 50–1000 m.
- **Chams**: tô kín từng bộ phận đối phương (đầu, thân, tay, chân) bằng quad mờ dưới lớp ESP.
  - **Through Walls** bật/tắt xuyên tường.
  - **Cham Transparency** 0.1–0.9.
  - Màu Chams riêng (exposed / occluded), chỉnh ở tab Colors.
  - Chams chạy độc lập kể cả khi ESP Master tắt; dùng chung Team Check và Max Distance.

### Items
- **Item ESP** với 7 nhóm bật/tắt riêng: Weapons, Ammo, Attachments, Armor & Backpacks, Medical, Throwables, Other.
- **Max Distance (m)** 10–300 m.

### Vehicles
- **Vehicle ESP**: vàng = có người lái, xanh lá = trống, đỏ = đã phá.
- **Show Driver**, **Health Bars**, **Max Distance (m)** 50–1000 m.

### Aim
- **Aim Assist** chỉ điều khiển chuột gốc (mouse-only), dùng đúng độ nhạy và InvertY của game.
- **Aim Key**: `Hold RMB`, `Toggle RMB`, `Always`.
- **Smoothness** 0.05–1.0, **FOV Radius** 20–400 px, **Max Distance** 50–1000 m.
- **Target Part**: Head, Torso, Root, Left Arm, Right Arm, Left Leg, Right Leg, Auto.
- **Priority**: Crosshair, Distance, Lowest Health.
- **Sticky Target** giữ mục tiêu đang khóa.
- **Prediction** + **Bullet Speed (m/s)** 300–1000; **Bullet Drop Helper** + **Drop Multiplier** 0.5–3.0 (bù đạn rơi theo gravity của game).
- **Wall Check**, **Team Check**, **3rd Person Mode**, **Ignore ForceField**, **Require Focus**.
- **FOV Circle** và đường chỉ mục tiêu.
- **Trigger Bot**: bán kính 1–30, delay 0–300 ms, tùy chọn **Only With Aim Key**, cooldown; bắn bằng mouse1 gốc.

### Colors
- Toàn bộ màu overlay và màu giao diện chỉnh trực tiếp bằng slider R / G / B (hex `#RRGGBB`), cập nhật live trong lúc kéo.
- Màu cho ESP, Chams, Item theo từng nhóm, Vehicle, Aim (FOV ring, line, dot) và UI.

### Config
- **Save Config / Load Config / Reset Defaults**.
- Lưu mọi thiết lập kể cả toàn bộ bảng màu vào `KobaltHub_config.json`.

### Kỹ thuật
- Overlay read-only: Drawing objects + ScreenGui đặt dưới `gethui()`. Không fire remote, không ghi gì vào DataModel.
- Dùng `CameraClientService.setCursorUnlocked("KobaltMenu")` để mở khóa chuột native; đọc sensitivity/InvertY từ `SettingsClientService`.
- Teardown sạch khi reload hoặc `cleanup()`.

---

## 2. KobaltSkinChanger — Skin Changer + Skins on Ground Loot

### Skin Changer
- **Picker 2 cột**: bấm ô **Weapon** hoặc **Skin** để mở bảng chọn.
  - Cột trái: 31 khẩu trong catalog, chấm màu rarity của skin đang pick cho khẩu đó; chia trang 11 dòng, có nút `< >`.
  - Cột phải: **Default** + toàn bộ skin của khẩu đang chọn; chia trang 11 dòng, có nút `< >`.
  - Bấm súng bên trái → cột phải đổi sang skin của súng đó; bấm skin → áp dụng ngay và quay lại màn hình chính; bấm Default → bỏ skin; **Done** để đóng.
- Catalog **506 skin / 31 vũ khí**: 271 Legendary, 89 Epic, 58 Rare, 57 Uncommon, 31 Common (game chưa có Mythic).
- Áp dụng cho khẩu đang mang của người chơi:
  - CombatGear: ghi attribute `SkinId` + marker trigger để watcher `TppGuns` của game tự dựng lại visual, đổi qua lại tức thì mà không cần respawn.
  - Viewmodel (góc nhìn thứ nhất): attribute `Skin_<weapon>` + gọi `onEquip` refresh.
- **Random Skin** và **Default Skin**.
- Mỗi khẩu lưu 1 pick riêng trong config, tự follow khi respawn/nhặt súng; summary card hiển thị pick hiện tại, rarity, tier auto và trạng thái ground loot.

### Skins on Ground Loot
- Quét `workspace.Loot`, phủ model súng đã skin lên từng khẩu trong catalog bằng `WeaponRig.build(weaponId, nil, { skin = skinId })`.
- Overlay: scale 0.8, căn đúng pivot của loot, strip toàn bộ FX (beam, trail, particle, light, attachment, highlight…), ẩn part gốc của loot (chỉ phía client) và phục hồi khi gỡ.
- **Sync Hand (mặc định)**: súng dưới đất mặc đúng skin đang pick trên tay cho khẩu đó — đổi skin trên tay là đất đổi theo ngay.
- **Auto Top**: bỏ qua pick trên tay, mỗi model loot bốc skin theo hash `weaponId:LootUid:salt`.
- Bốc Auto chỉ chọn **Legendary / Mythic**; khẩu không có Legendary/Mythic (melee, súng lục: Crowbar, Machete, Pan, Sickle, P18C, P92, R1895) rơi về rarity cao nhất hiện có (Epic).
- **Reroll Loot** (tăng salt, đổi toàn bộ skin loot theo hash), **Rescan Now**.
- **Max Distance** 10–300 m (met), **Max Skinned Loot** 1–48 (gần nhất trước).
- Cache template tối đa 40 mẫu; bỏ qua lựu đạn (Frag, Smoke, Stun, Molotov) và vật phẩm không có trong catalog.
- **Asset streaming**: tự gửi `AssetRequest` của game (tối đa 48 tên mỗi call, batch tối đa 96 tên mỗi 0.5 s), poll `WeaponRig.isSkinReady` mỗi vòng quét và retry 5 s một lần cho tới khi skin dựng được — không bỏ skin nào vì timeout.

### Config
- Tự lưu sau ~0.4 s mỗi khi đổi thiết lập; tab Config có **Save Config / Reload Config / Reset Defaults / Cleanup & Unload**.
- File `KobaltSkinChanger_config.json`. Config cũ dùng `lootMode` `Random`/`Chosen` tự chuyển sang `Sync`.

### Điều khiển
- `RightShift`: mở/đóng menu. `KobaltSkinChangerMenu`: cursor key native để mở khóa chuột.
- Kéo thanh tiêu đề để dời menu; kéo slider để chỉnh; nút `x` để đóng.

### Kỹ thuật
- Visual thuần client: không ghi trạng thái game, không gửi remote ngoài `AssetRequest` có sẵn của game để stream skin.
- Teardown khi cleanup/reload: khôi phục `SkinId`, trigger, `Skin_<weapon>`, transparency loot, xoá overlay/template/GUI, ngắt signal, unbind render step.

---

## API `getgenv()`

### `getgenv().KobaltHub`
`cfg`, `setMenu(open, tab)`, `toggleMenu()`, `setTab(tab)`, `getActiveTab()`, `clickAt(x, y)`, `getPanelPos()`, `setPanelPos(x, y)`, `layout()`, `saveConfig()`, `loadConfig()`, `resetConfig()`, `isMenuOpen()`, `state()`, `cleanup()`.

### `getgenv().KobaltSkinChanger`
`cfg`, `setMenu(open, tab)`, `toggleMenu()`, `isMenuOpen()`, `setTab(tab)`, `getActiveTab()`, `getPanelPos()`, `setPanelPos(x, y)`, `layout()`, `clickAt(x, y)`, `click(id)`, `clickSliderAt(id, pct)`, `setSlider(key, value)`, `weapons()`, `skins(weaponId)`, `topSkins(weaponId)`, `topTierLabel(weaponId)`, `selectWeapon(weaponId)`, `isPickerOpen()`, `openPicker(pane)`, `closePicker()`, `pickerEntries()`, `getWeaponSkin(weaponId)`, `setWeaponSkin(weaponId, skinId)`, `saveConfig()`, `loadConfig()`, `reloadConfig()`, `resetConfig()`, `gearList()`, `lpAttrs()`, `lootList()`, `state()`, `cleanup()`.

Region id chính của menu: `toggle:enabled`, `openPicker:weapon`, `openPicker:skin`, `btn:random`, `btn:default`, `picker:close`, `picker:weapon:<weaponId>`, `picker:skin:<skinId>`, `picker:default`, `picker:wprev`, `picker:wnext`, `picker:sprev`, `picker:snext`, `toggle:lootEnabled`, `mode:Sync`, `mode:Auto`, `slider:lootMaxDist`, `slider:lootMaxActive`, `btn:reroll`, `btn:rescan`, `btn:save`, `btn:reload`, `btn:reset`, `btn:cleanup`.

---

## Cấu trúc thư mục

```
workspace/
├── KobaltHub.luau
├── KobaltSkinChanger.luau
├── KobaltHub_config.json          (tự tạo khi lưu)
└── KobaltSkinChanger_config.json  (tự tạo khi lưu)
```

Hai script hoàn toàn độc lập: chạy riêng hoặc chạy cùng lúc đều được — phím menu, cursor key và file config riêng.
