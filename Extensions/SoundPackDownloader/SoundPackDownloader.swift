import BackgroundAssets
import ExtensionFoundation
import StoreKit

/// 59 · Apple-hosted asset packs need a downloader extension that adopts `StoreDownloaderExtension`
/// (Apple calls a missing one a programmer error once `AssetPackManager` is used). The system does
/// the downloading; every pack is on-demand, so the app decides when one is fetched.
///
/// Built and embedded only when the project is generated with `GRILLA_ASSET_PACKS=YES`, which also
/// adds the App Group and the Background Assets Info.plist keys. Off by default and in every CI and
/// IPA build: there is no paid developer account yet, and builds download packs from our own server
/// (`URLSessionPackSource`). Group P owns this folder.
@main
struct SoundPackDownloader: StoreDownloaderExtension {
    func shouldDownload(_ assetPack: AssetPack) -> Bool {
        true
    }
}
