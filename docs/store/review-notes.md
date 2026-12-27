# Notes for App Review

BOKKI Editor joins clips, lets people remove and restore scenes, and exports a new video. The original files remain unchanged. No sign-in, subscription, or in-app purchase is needed for editing or export.

## Try the editor

1. Start with the built-in practice videos, or grant Photos access and select several short videos.
2. Play the clips in sequence. Select a clip on the timeline, split it and delete a section. The removed section stays visible with diagonal lines. Select it to restore it, or use Undo.
3. Tap Export and save a new copy. Allow Photos access to save. The originals stay in the library. For the fastest export, use clips recorded with the same settings and avoid adding effects. Some formats and edits require rendering.

## Optional connections

Local editing works without a network connection when the media is on the device. Photos may download iCloud originals. The bundled FFmpeg decoder works locally. PostHog analytics is disabled in this build.

Optional caption generation and narration use the user's own ElevenLabs API key. Users can preview caption audio locally. After confirmation the service receives the selected audio for captions or text and a voice ID for narration. Requests may consume the user's credits.

The optional BOKKI BYOA connection is managed separately. Sharing a suggestion sends command and target identifiers and options, not the source video. Neither external service is required for the steps above.
