# Dollhouse → Sanal Tur, Polycam Referansıyla

## Kararlar
- Sıra: **Önce Dollhouse**, sonra Sanal Tur.
- Dollhouse: **A → B → D** (renk + framing → duvara foto projeksiyonu → LiDAR mesh + bake).
- Sanal Tur: 360° küre + waypoint kaldırılacak; Polycam tarzı **alt slider + `Frame N of M` + `<`/`>` + iki `Image` crossfade**.

## Referans kaynak durumu
Polycam iOS uygulamasının UI kodu açık kaynak değil. `github.com/PolyCam/polyform` yalnız Python raw-data dönüştürücü; pratik çıkarım: keyframe başına `image + intrinsics + extrinsics + depth` taşıyor. Bu yüzden `CapturedNode`'a **intrinsics + çözünürlük** ekliyoruz (Faz 2 ve 3'te gerekli).

## Hedef mimari

```mermaid
flowchart LR
  Scan[RoomPlan Scan] --> Nodes[CapturedNode: image + transform + intrinsics + resolution]
  Scan -. LiDAR .-> Mesh[ARMeshAnchor toplama Faz3]
  Nodes --> Dollhouse[Dollhouse: Faz1 renk Faz2 duvar foto Faz3 bake mesh]
  Nodes --> Tour[Sanal Tur: SwiftUI keyframe playback]
  Mesh --> Dollhouse
```

---

## FAZ 1 — Dollhouse A: framing + renkli kategori materyalleri
**Dosya:** `RoomScannerApp/DollhouseARViewContainer.swift`

**Framing:**
- `bounds = rootEntity.visualBounds(relativeTo: nil)`
- `diag = sqrt(ext.x² + ext.z²)`
- `fovY ≈ π/3` (RealityKit default)
- `distance = diag / (2 * tan(fovY/2)) * 0.9`
- `camPos = bounds.center + SIMD3(0, ext.y*0.9 + 0.5, distance)`
- `cameraAnchor.look(at: bounds.center, from: camPos, relativeTo: nil)`

**Kategori renkleri** (`SimpleMaterial(color:, isMetallic:false)`):
- Duvar: `#F5EFE6` · Zemin: `#D8B78A` · Kapı: `#6B4423` · Pencere: `#8FB7D9 α 0.35`
- Mobilya (`CapturedRoom.Object.Category`):
  - `sofa` #E8B8B8 · `bed` #EAD8B8 · `table` #C39865 · `chair` #8B6F47 · `stool` #A67C52
  - `storage` #D4C4A8 · `refrigerator` #CDD6DC · `oven`/`stove` #6E7580 · `dishwasher` #D0D5D8
  - `sink` #E0E4E7 · `washerDryer` #D8D8D8 · `television` #2B2B2B · `fireplace` #7A5647
  - `toilet`/`bathtub` #F2F4F6 · `stairs` #B8A68A · default `.lightGray`

---

## FAZ 2 — Dollhouse B: duvara foto projeksiyonu
**Dosyalar:** `RoomScannerApp/RoomCaptureController.swift`, `RoomScannerApp/DollhouseARViewContainer.swift`

1. `CapturedNode`'a `intrinsics: simd_float3x3` ve `imageResolution: CGSize` eklenir; her karede doldurulur.
2. Her duvar için en uygun node'u seçen skorlama fonksiyonu yazılır (kameranın duvara bakması + hizalama + mesafe).
3. Seçilen node'un fotoğrafı `UnlitMaterial` baseColor olarak duvar kutusuna uygulanır.

UV kısıtı: `generateBox` aynı texture'u 6 yüze bindirir. Kabul edilebilir değilse Faz 2.5'te özel mesh + UV.

---

## FAZ 3 — Dollhouse D: LiDAR mesh + projektif bake (opsiyonel)
**Yeni dosyalar:** `RoomScannerApp/LiDARMeshCollector.swift`, `RoomScannerApp/ProjectiveTexturing.swift`

1. `ARMeshAnchor` toplama: RoomPlan `arSession` üzerinden dene, olmazsa 10–15 sn'lik ikinci tarama.
2. Mesh vertex'leri için Faz 2 skorlamasıyla en iyi fotoğrafı seçip ters projeksiyonla `vertexColors` bake et.
3. Dollhouse'ta "Basit ↔ Detaylı" toggle'ı.

Başlamadan önce kullanıcı onayı alınacak.

---

## FAZ 4 — Sanal Tur: Polycam tarzı keyframe playback
**Dosyalar:** yeni `RoomScannerApp/VirtualTourView.swift`, güncelle `RoomScannerApp/DollhouseView.swift`, temizle `RoomScannerApp/DollhouseARViewContainer.swift`

- `VirtualTourView`: iki `Image(uiImage:)` crossfade, `Frame N of M` pill, `Slider`, `<`/`>` butonlar, boş durum mesajı.
- `DollhouseView`: `appState == .virtualTour` iken `VirtualTourView` göster, dollhouse AR view'u gizle.
- `DollhouseARViewContainer` temizliği: `photoSphereEntity`, `photoSphereAnchor`, `waypointEntities`, `lookPanGesture`, `teleportTapGesture`, `lookYaw`, `setupVirtualTourGestures`, `handleLookPan`, `handleTeleportTap`, `showPhotoSphere` kaldırılır. `normalisedOrientation()` extension kalır (Faz 2'de kullanılacak).

---

## Her faz sonu doğrulama

```bash
xcodebuild -project RoomScanner.xcodeproj -scheme RoomScanner -configuration Debug \
  -destination 'id=00008120-000A59923A6BC01E' \
  DEVELOPMENT_TEAM=TJTHXZQR5T -allowProvisioningUpdates \
  -derivedDataPath ./build-device build

xcrun devicectl device install app --device Sercan \
  ./build-device/Build/Products/Debug-iphoneos/RoomScanner.app

xcrun devicectl device process launch --device Sercan com.polyej2.RoomScanner --activate
```

## Kapsam dışı
2D Kat Planı, Ölç, Yorum, Senkronize et, Video sekmeleri; oda semantik etiketleri; minimap; global pose optimizasyonu; USDZ mobilya modelleri; Polycam'in mesh-warp crossfade "walk" animasyonu.
