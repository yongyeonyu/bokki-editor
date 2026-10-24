import FinalierProjectFormatKit
import Foundation

/// The documents BOKKI writes into a FINALiER package.
///
/// The values are kept as one constant per top-level key rather than as a single `settings.json` string, because
/// the key set is a format contract shared with FINALiER while the values are BOKKI's own defaults. A single string
/// gave the key set two owners: a rename on either side silently reset every setting in the other app, and there was
/// no way to see which key had moved.
///
/// The key set now comes from the format kit (`FinalierSettingsKeys`), so neither app writes it out. What is left
/// here is only the values.
enum FinalierTemplates {
    /// `settings.json` -> `user_settings`.
    static let userSettings = ##"""
{"auto_caption_aligns_cuts_and_gaps_on_start":true,"auto_cut_boundary_during_vad_enabled":true,"clip_analysis_precision_step":0,"editor_interface_settings":{"accentTheme":"blue","autoCaptionEnabled":true,"autoCaptionUsesDL":true,"autoCaptionUsesLoRA":true,"clipAnalysisEnabled":true,"enableMagnetSnapping":true,"fastSearchMaximumRate":6,"invertsTrackpadDirection":true,"magnetSnappingStrengthStep":0,"playbackWidgetPosition":"topOfTouchpad","playheadEraserTarget":"clip","playheadSliceAction":"clip","portraitKeyboardPosition":"belowTrackpad","recordingFormat":"wav","recordingQuality":"high","showsSubtitleEditLog":true,"showsSubtitleEndTime":true,"showsSubtitlePreviewWidget":true,"showsSubtitleStartTime":true,"showsTimeFrameWidget":true,"showsVADRegions":false,"silenceRemovalThreshold":0.2,"speakerLearningEnabled":true,"speakerRecognitionEnabled":false,"speakerRecognitionMaximumSpeakerCount":2,"specialButtonKeyBindings":[],"specialButtonPlacements":["skipBoundaries","playPause","cutSubtitle","cutClip","lassoSelection","undo"],"subtitleSaveFormat":"plain","subtitleTimeDisplayFormat":"clock","textSizeStep":-4,"timeFrameWidgetLocation":"playhead","trackpadHapticsEnabled":true,"trackpadHorizontalSensitivityStep":0,"trackpadToolColumnSide":"right","videoExportAV1Profile":"main_8bit_420_sdr","videoExportFormat":"mp4","videoExportLoudnessNormalizationEnabled":false,"videoExportTargetLUFS":-16,"voiceInputMicrophoneGainDecibels":5,"waveformFloor":0.15,"waveformHeightScale":1,"waveformVADEnabled":true,"waveformVADNoiseSuppressionEnabled":true,"waveformVADPresetLevel":10,"zoomWindowDurationSeconds":8},"schema_version":"taption.project_user_settings.v3","silence_cut_auto_delete_enabled":false,"silence_cut_minimum_seconds":0.5,"silence_cut_speech_guard_seconds":0.2,"silence_cut_split_enabled":false,"speaker_diarization_engine_id":"on_device_acoustic_window_cluster_v2","subtitle_auto_snap_to_cut_enabled":true,"subtitle_style":{"alignment":"center","backgroundColorHex":"#000000","backgroundCornerRadius":10,"backgroundFitPreset":50,"backgroundHeight":0,"backgroundMargin":10,"backgroundOpacityPercent":50,"backgroundWidth":0,"backgroundWidthMode":"manual","borderColorHex":"#000000","borderWidth":0,"fontFamily":"Apple SD Gothic Neo","fontSize":40,"iconAlignmentMode":"off","isBackgroundEnabled":true,"isBold":true,"isShadowEnabled":false,"isSpeakerEnabled":true,"lineSpacing":10,"shadowColorHex":"#000000","shadowOffsetX":0,"shadowOffsetY":0,"speakerAvatarBorderStyles":[{"colorHex":"","lineStyle":"solid","width":2},{"colorHex":"","lineStyle":"solid","width":2},{"colorHex":"","lineStyle":"solid","width":2},{"colorHex":"","lineStyle":"solid","width":2}],"speakerAvatarProjectConfiguration":{"schemaVersion":1,"shape":"circle","speakerBehaviors":[{"animationSeed":1,"mode":"automatic"},{"animationSeed":2,"mode":"automatic"},{"animationSeed":3,"mode":"automatic"},{"animationSeed":4,"mode":"automatic"}]},"speakerS1AvatarBackgroundColorHex":"","speakerS1AvatarCropMode":"circle","speakerS1AvatarShowsBorder":true,"speakerS1ColorHex":"#579DFF","speakerS1Image":"","speakerS1Prefix":"","speakerS1PrefixStyle":{"backgroundColorHex":"#000000","backgroundCornerRadius":10,"backgroundMargin":10,"backgroundOpacityPercent":50,"borderColorHex":"#000000","borderWidth":0,"fontFamily":"Apple SD Gothic Neo","fontSize":30,"isBackgroundEnabled":false,"isBold":true,"isShadowEnabled":false,"shadowColorHex":"#000000","shadowOffsetX":0,"shadowOffsetY":0,"spacingAdjustmentPercent":0,"textColorHex":"#FFFFFF","usesCustomFont":true,"usesCustomTextColor":false},"speakerS2AvatarBackgroundColorHex":"","speakerS2AvatarCropMode":"circle","speakerS2AvatarShowsBorder":true,"speakerS2ColorHex":"#75C76B","speakerS2Image":"","speakerS2Prefix":"","speakerS2PrefixStyle":{"backgroundColorHex":"#000000","backgroundCornerRadius":10,"backgroundMargin":10,"backgroundOpacityPercent":50,"borderColorHex":"#000000","borderWidth":0,"fontFamily":"Apple SD Gothic Neo","fontSize":30,"isBackgroundEnabled":false,"isBold":true,"isShadowEnabled":false,"shadowColorHex":"#000000","shadowOffsetX":0,"shadowOffsetY":0,"spacingAdjustmentPercent":0,"textColorHex":"#FFFFFF","usesCustomFont":true,"usesCustomTextColor":false},"speakerS3AvatarBackgroundColorHex":"","speakerS3AvatarCropMode":"circle","speakerS3AvatarShowsBorder":true,"speakerS3ColorHex":"#FF9F2F","speakerS3Image":"","speakerS3Prefix":"","speakerS3PrefixStyle":{"backgroundColorHex":"#000000","backgroundCornerRadius":10,"backgroundMargin":10,"backgroundOpacityPercent":50,"borderColorHex":"#000000","borderWidth":0,"fontFamily":"Apple SD Gothic Neo","fontSize":30,"isBackgroundEnabled":false,"isBold":true,"isShadowEnabled":false,"shadowColorHex":"#000000","shadowOffsetX":0,"shadowOffsetY":0,"spacingAdjustmentPercent":0,"textColorHex":"#FFFFFF","usesCustomFont":true,"usesCustomTextColor":false},"speakerS4AvatarBackgroundColorHex":"","speakerS4AvatarCropMode":"circle","speakerS4AvatarShowsBorder":true,"speakerS4ColorHex":"#D682FF","speakerS4Image":"","speakerS4Prefix":"","speakerS4PrefixStyle":{"backgroundColorHex":"#000000","backgroundCornerRadius":10,"backgroundMargin":10,"backgroundOpacityPercent":50,"borderColorHex":"#000000","borderWidth":0,"fontFamily":"Apple SD Gothic Neo","fontSize":30,"isBackgroundEnabled":false,"isBold":true,"isShadowEnabled":false,"shadowColorHex":"#000000","shadowOffsetX":0,"shadowOffsetY":0,"spacingAdjustmentPercent":0,"textColorHex":"#FFFFFF","usesCustomFont":true,"usesCustomTextColor":false},"textColorHex":"#FFFFFF","usesSpeakerColorTags":false,"verticalOffset":0},"trackpad_detail_search_rate":0.8,"video_canvas_display_settings":{"aspectRatioPreset":"source","customAspectHeight":9,"customAspectWidth":16,"customHeight":1080,"customWidth":1920,"fitMethod":"fit","linkedScale":1,"positionX":0,"positionY":0,"resolutionPreset":"source","scaleX":1,"scaleY":1}}
"""##

    /// `settings.json` -> `edit_environment`.
    static let editEnvironment = ##"""
{"editor":{"last_playhead_frame":0,"subtitle_segment_count":0,"subtitle_storage":"finalier_generation"},"media":{"media_source":"file"},"schema_version":"TaptionEditEnvironment.v1"}
"""##

    /// `settings.json` -> `video_canvas_display_settings`.
    static let videoCanvasDisplaySettings = ##"""
{"aspectRatioPreset":"source","customAspectHeight":9,"customAspectWidth":16,"customHeight":1080,"customWidth":1920,"fitMethod":"fit","linkedScale":1,"positionX":0,"positionY":0,"resolutionPreset":"source","scaleX":1,"scaleY":1}
"""##

    /// `settings.json` -> `waveform_vad_settings`.
    static let waveformVADSettings = ##"""
{"dynamicNoiseMultiplier":2.1,"dynamicPeakFactor":0.205,"energyLeadingPadding":0.01,"energyMinimumSpeechDuration":0.11,"energySilenceHoldDuration":0.05500000000000001,"energyThreshold":0.045,"energyTrailingPadding":0.0125,"frameDurationMilliseconds":20,"leadingPadding":0.0125,"mergeGapTolerance":0.011000000000000001,"minimumIntersectionDuration":0.05,"minimumSpeechDuration":0.235,"mode":2,"silenceHoldDuration":0.1175,"trailingPadding":0.03}
"""##

    /// `settings.json` -> `waveform_vad_enabled`.
    static let waveformVADEnabled = true

    /// `settings.json` -> `waveform_vad_noise_suppression_enabled`.
    static let waveformVADNoiseSuppressionEnabled = false

    /// `translations.json` with translation off and no tracks.
    static let translations = ##"""
{"payload_sha256":"aec980e09bf1f30f3a9e8dcc1f43e54f760b48612895d42dabdc162be8ba4170","schema":"taption.subtitle_translation_tracks.v1","state":{"isEnabled":false,"outputStyle":"translated_only","providerID":"apple","targetLanguageTags":[],"tracks":[]}}
"""##

    /// A blob that will not parse: a programming error in the constants above, never a user-facing failure.
    enum TemplateError: Error, CustomStringConvertible {
        case malformed(String)
        var description: String {
            switch self {
            case .malformed(let key): "FinalierTemplates.\(key) is not a JSON object"
            }
        }
    }

    /// The whole `settings.json`.
    ///
    /// The shape — which keys, in what nesting, with which schema literal — belongs to the format, so the kit's
    /// `FinalierSettingsBuilder` writes it and `FinalierSettingsContract` checks the result here, at the producer,
    /// rather than leaving FINALiER to discover a missing key when it opens the file.
    static func settingsDocument() throws -> TaptionFinalierJSONValue {
        let document = FinalierSettingsBuilder.make(
            userSettings: try object(userSettings, key: "user_settings"),
            editEnvironment: zeroingPlayhead(try object(editEnvironment, key: "edit_environment")),
            videoCanvasDisplaySettings: try object(videoCanvasDisplaySettings, key: "video_canvas_display_settings"),
            waveformVADSettings: try object(waveformVADSettings, key: "waveform_vad_settings"),
            speechRanges: .array([]),
            waveformVADEnabled: waveformVADEnabled,
            waveformVADNoiseSuppressionEnabled: waveformVADNoiseSuppressionEnabled,
            // written as an empty list rather than omitted: older FINALiER builds read the key, and an absent key
            // there means "unknown", not "none"
            speechAnalysisProvenances: .array([]),
            referenceTracks: .array([])
        )
        try FinalierSettingsContract.validate(document)
        return document
    }

    /// A blob as the kit's JSON model. The blobs stay JSON text because they are copied verbatim from the app that
    /// produced them; parsing them here is what lets the builder place them without knowing their contents.
    static func object(_ blob: String, key: String) throws -> TaptionFinalierJSONValue {
        let value = try TaptionFinalierCodec.decode(TaptionFinalierJSONValue.self, from: Data(blob.utf8))
        guard case .object = value else { throw TemplateError.malformed(key) }
        return value
    }

    /// `last_playhead_frame` is the one edit-environment value BOKKI owns: a package opens at the start of the film,
    /// whatever the copied template said. Setting it here rather than trusting the blob keeps that true when the blob
    /// is refreshed from a FINALiER session that saved mid-film.
    static func zeroingPlayhead(_ environment: TaptionFinalierJSONValue) -> TaptionFinalierJSONValue {
        guard case .object(var root) = environment, case .object(var editor)? = root["editor"] else {
            return environment
        }
        editor["last_playhead_frame"] = .int(0)
        root["editor"] = .object(editor)
        return .object(root)
    }
}
