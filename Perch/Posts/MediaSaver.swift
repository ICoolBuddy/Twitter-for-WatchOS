import Foundation
import CoreGraphics
import Photos
import UIKit
import XKit

/// Saves one gallery attachment to the user's photo library with add-only
/// access, so Perch never needs to read Photos.
enum MediaSaveError: LocalizedError {
    case denied
    case noVideo
    case downloadFailed

    var errorDescription: String? {
        switch self {
        case .denied: return "Allow Photos access in Settings to save."
        case .noVideo: return "This video can't be saved."
        case .downloadFailed: return "Couldn't download this video."
        }
    }
}

enum MediaSaver {
    static func save(_ media: XMedia) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw MediaSaveError.denied }

        switch media.type {
        case .photo:
            let image: CGImage
            do {
                image = try await ImageLoader.shared.load(media.fullURL, maxPixel: 2400)
            } catch {
                throw MediaSaveError.downloadFailed
            }
            let ui = UIImage(cgImage: image)
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAsset(from: ui)
            }
        case .video, .gif:
            guard let url = media.playbackURL(maxBitrate: 2_000_000) ?? media.lowestBitrateMP4 else {
                throw MediaSaveError.noVideo
            }
            let downloaded: (URL, URLResponse)
            do {
                downloaded = try await URLSession.shared.download(from: url)
            } catch {
                throw MediaSaveError.downloadFailed
            }
            let temporary = downloaded.0
            let response = downloaded.1
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                try? FileManager.default.removeItem(at: temporary)
                throw MediaSaveError.downloadFailed
            }
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("perch-\(UUID().uuidString).mp4")
            try? FileManager.default.removeItem(at: file)
            do {
                try FileManager.default.moveItem(at: temporary, to: file)
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                throw MediaSaveError.downloadFailed
            }
            defer { try? FileManager.default.removeItem(at: file) }
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: file, options: nil)
            }
        }
    }
}
