# Template Previews

Optional catalog preview images for native templates, exported by the same
developer workflow that exports the `.watchface` file. Name each preview after
the `previewAssetName` in `TemplateManifests/template-catalog.json`:

- `Listenify-Modular-preview.png|jpg|jpeg`
- `Listenify-Modular-Minimal-preview.png|jpg|jpeg`
- `Listenify-Photos-preview.png|jpg|jpeg`
- `Listenify-Analog-preview.png|jpg|jpeg`
- `Listenify-Digital-preview.png|jpg|jpeg`

Previews are shown only when present. Listenify never generates a fake
"native preview" from a bundle; without a preview the installation screen
labels the canvas as the Listenify design preview and lists the template's
known contents.
