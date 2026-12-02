struct MediaFileSignature {
    let kind: MediaFormats.Kind
    let subformat: String
    let extensions: Set<String>

    init(_ kind: MediaFormats.Kind, _ subformat: String, _ aliases: Set<String> = []) {
        self.kind = kind
        self.subformat = subformat
        self.extensions = aliases.union([subformat])
    }
}
