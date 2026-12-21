import Foundation

/// Broad kind of a file. Used to group formats and to choose the viewer that
/// opens a file.
public enum FileCategory: String, CaseIterable, Codable, Sendable {
    case image
    case pdf
    case document
    case spreadsheet
    case slides
    case video
    case audio
    case ebook
    case archive
    case font
    case cad
    case threeD = "3d"
    case geospatial
    case code
    case other

    public var title: String {
        switch self {
        case .image: return "Image"
        case .pdf: return "PDF"
        case .document: return "Document"
        case .spreadsheet: return "Spreadsheet"
        case .slides: return "Slides"
        case .video: return "Video"
        case .audio: return "Audio"
        case .ebook: return "E-book"
        case .archive: return "Archive"
        case .font: return "Font"
        case .cad: return "CAD"
        case .threeD: return "3D"
        case .geospatial: return "Geospatial"
        case .code: return "Code and Text"
        case .other: return "Other"
        }
    }
}

/// A viewer that Aster can use for a file, now or in a later slice.
public enum FormatViewer: String, CaseIterable, Codable, Sendable {
    /// The built-in Quick Look preview pane and Quick Look panel.
    case quickLook
    /// The Aster file browser. Folders open in it.
    case browser

    public var displayName: String {
        switch self {
        case .quickLook: return "Quick Look"
        case .browser: return "Aster Browser"
        }
    }
}

/// One entry in the format catalogue. This is the single source of truth for
/// which extensions Aster knows and how it handles them.
public struct FileFormat: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let category: FileCategory
    /// Lowercase extensions without a leading dot.
    public let extensions: [String]
    /// The viewer that opens this format. `nil` means no viewer exists yet.
    public let viewer: FormatViewer?

    public init(id: String, name: String, category: FileCategory, extensions: [String], viewer: FormatViewer?) {
        self.id = id
        self.name = name
        self.category = category
        self.extensions = extensions
        self.viewer = viewer
    }

    /// True when Aster can already open or preview this format.
    public var hasViewer: Bool { viewer != nil }
}

public enum FileFormatCatalogue {
    /// Every format Aster can recognise, with the category and viewer.
    public static let formats: [FileFormat] = [
        // MARK: Image
        FileFormat(id: "png", name: "PNG image", category: .image, extensions: ["png"], viewer: .quickLook),
        FileFormat(id: "jpeg", name: "JPEG image", category: .image, extensions: ["jpg", "jpeg", "jpe", "jfif"], viewer: .quickLook),
        FileFormat(id: "webp", name: "WebP image", category: .image, extensions: ["webp"], viewer: .quickLook),
        FileFormat(id: "gif", name: "GIF image", category: .image, extensions: ["gif"], viewer: .quickLook),
        FileFormat(id: "bmp", name: "Bitmap image", category: .image, extensions: ["bmp", "dib"], viewer: .quickLook),
        FileFormat(id: "tiff", name: "TIFF image", category: .image, extensions: ["tif", "tiff"], viewer: .quickLook),
        FileFormat(id: "ico", name: "Icon", category: .image, extensions: ["ico"], viewer: .quickLook),
        FileFormat(id: "icns", name: "Apple icon", category: .image, extensions: ["icns"], viewer: .quickLook),
        FileFormat(id: "heic", name: "HEIF image", category: .image, extensions: ["heic", "heif"], viewer: .quickLook),
        FileFormat(id: "avif", name: "AVIF image", category: .image, extensions: ["avif"], viewer: .quickLook),
        FileFormat(id: "jxl", name: "JPEG XL image", category: .image, extensions: ["jxl"], viewer: .quickLook),
        FileFormat(id: "jp2", name: "JPEG 2000 image", category: .image, extensions: ["jp2", "j2k", "jpf", "jpx"], viewer: .quickLook),
        FileFormat(id: "psd", name: "Photoshop document", category: .image, extensions: ["psd", "psb"], viewer: .quickLook),
        FileFormat(id: "tga", name: "TGA image", category: .image, extensions: ["tga", "targa"], viewer: .quickLook),
        FileFormat(id: "exr", name: "OpenEXR image", category: .image, extensions: ["exr"], viewer: .quickLook),
        FileFormat(id: "hdr", name: "Radiance HDR image", category: .image, extensions: ["hdr"], viewer: .quickLook),
        FileFormat(id: "svg", name: "SVG image", category: .image, extensions: ["svg", "svgz"], viewer: .quickLook),
        FileFormat(id: "raw", name: "Camera RAW image", category: .image, extensions: ["dng", "cr2", "cr3", "crw", "nef", "arw", "orf", "rw2", "raf", "pef", "srw", "x3f", "raw"], viewer: .quickLook),
        FileFormat(id: "xcf", name: "GIMP image", category: .image, extensions: ["xcf"], viewer: nil),
        FileFormat(id: "kra", name: "Krita image", category: .image, extensions: ["kra"], viewer: nil),
        FileFormat(id: "qoi", name: "QOI image", category: .image, extensions: ["qoi"], viewer: nil),
        FileFormat(id: "pcx", name: "PCX image", category: .image, extensions: ["pcx"], viewer: nil),
        FileFormat(id: "netpbm", name: "Netpbm image", category: .image, extensions: ["ppm", "pgm", "pbm", "pnm"], viewer: .quickLook),
        FileFormat(id: "fits", name: "FITS image", category: .image, extensions: ["fits"], viewer: nil),
        FileFormat(id: "dicom", name: "DICOM image", category: .image, extensions: ["dcm", "dicom"], viewer: nil),

        // MARK: PDF
        FileFormat(id: "pdf", name: "PDF document", category: .pdf, extensions: ["pdf"], viewer: .quickLook),
        FileFormat(id: "pdfa", name: "PDF/A document", category: .pdf, extensions: ["pdfa"], viewer: .quickLook),

        // MARK: Document
        FileFormat(id: "doc", name: "Word document", category: .document, extensions: ["doc"], viewer: .quickLook),
        FileFormat(id: "docx", name: "Word document", category: .document, extensions: ["docx", "docm", "dotx", "dotm"], viewer: .quickLook),
        FileFormat(id: "odt", name: "OpenDocument text", category: .document, extensions: ["odt", "ott"], viewer: .quickLook),
        FileFormat(id: "rtf", name: "Rich Text document", category: .document, extensions: ["rtf"], viewer: .quickLook),
        FileFormat(id: "eps", name: "EPS document", category: .other, extensions: ["eps"], viewer: nil),
        FileFormat(id: "ps", name: "PostScript document", category: .other, extensions: ["ps"], viewer: nil),
        FileFormat(id: "pages", name: "Pages document", category: .document, extensions: ["pages"], viewer: .quickLook),
        FileFormat(id: "wpd", name: "WordPerfect document", category: .document, extensions: ["wpd", "wps"], viewer: nil),
        FileFormat(id: "xps", name: "XPS document", category: .document, extensions: ["xps", "oxps"], viewer: nil),
        FileFormat(id: "ofd", name: "OFD document", category: .document, extensions: ["ofd"], viewer: nil),
        FileFormat(id: "hwp", name: "Hangul document", category: .document, extensions: ["hwp"], viewer: nil),
        FileFormat(id: "hwpx", name: "Hangul XML document", category: .document, extensions: ["hwpx"], viewer: nil),
        FileFormat(id: "abw", name: "AbiWord document", category: .document, extensions: ["abw"], viewer: nil),
        FileFormat(id: "eml", name: "Email message", category: .document, extensions: ["eml"], viewer: .quickLook),

        // MARK: Spreadsheet
        FileFormat(id: "xls", name: "Excel spreadsheet", category: .spreadsheet, extensions: ["xls"], viewer: .quickLook),
        FileFormat(id: "xlsx", name: "Excel workbook", category: .spreadsheet, extensions: ["xlsx", "xlsm", "xltx", "xltm", "xlsb"], viewer: .quickLook),
        FileFormat(id: "ods", name: "OpenDocument spreadsheet", category: .spreadsheet, extensions: ["ods", "ots"], viewer: .quickLook),
        FileFormat(id: "numbers", name: "Numbers spreadsheet", category: .spreadsheet, extensions: ["numbers"], viewer: .quickLook),
        FileFormat(id: "csv", name: "CSV table", category: .spreadsheet, extensions: ["csv", "tsv"], viewer: .quickLook),

        // MARK: Slides
        FileFormat(id: "ppt", name: "PowerPoint presentation", category: .slides, extensions: ["ppt"], viewer: .quickLook),
        FileFormat(id: "pptx", name: "PowerPoint presentation", category: .slides, extensions: ["pptx", "pptm", "potx", "potm", "ppsx", "ppsm"], viewer: .quickLook),
        FileFormat(id: "odp", name: "OpenDocument presentation", category: .slides, extensions: ["odp", "otp", "fodp"], viewer: .quickLook),
        FileFormat(id: "key", name: "Keynote presentation", category: .slides, extensions: ["key"], viewer: .quickLook),

        // MARK: Video
        FileFormat(id: "mp4", name: "MPEG-4 video", category: .video, extensions: ["mp4", "m4v", "m4s"], viewer: .quickLook),
        FileFormat(id: "mov", name: "QuickTime movie", category: .video, extensions: ["mov", "qt"], viewer: .quickLook),
        FileFormat(id: "mkv", name: "Matroska video", category: .video, extensions: ["mkv"], viewer: .quickLook),
        FileFormat(id: "webm", name: "WebM video", category: .video, extensions: ["webm"], viewer: .quickLook),
        FileFormat(id: "avi", name: "AVI video", category: .video, extensions: ["avi"], viewer: .quickLook),
        FileFormat(id: "wmv", name: "Windows Media video", category: .video, extensions: ["wmv", "asf"], viewer: .quickLook),
        FileFormat(id: "flv", name: "Flash video", category: .video, extensions: ["flv", "f4v"], viewer: .quickLook),
        FileFormat(id: "mpeg", name: "MPEG video", category: .video, extensions: ["mpg", "mpeg", "mpe", "m2v"], viewer: .quickLook),
        FileFormat(id: "m2ts", name: "Transport stream", category: .video, extensions: ["m2ts"], viewer: .quickLook),
        FileFormat(id: "vob", name: "DVD video", category: .video, extensions: ["vob", "ifo"], viewer: .quickLook),
        FileFormat(id: "ogv", name: "Ogg video", category: .video, extensions: ["ogv"], viewer: .quickLook),
        FileFormat(id: "3gp", name: "3GPP video", category: .video, extensions: ["3gp", "3g2"], viewer: .quickLook),
        FileFormat(id: "mxf", name: "MXF video", category: .video, extensions: ["mxf"], viewer: nil),
        FileFormat(id: "rm", name: "RealMedia video", category: .video, extensions: ["rm", "rmvb"], viewer: nil),
        FileFormat(id: "swf", name: "Flash animation", category: .video, extensions: ["swf"], viewer: nil),
        FileFormat(id: "dv", name: "DV video", category: .video, extensions: ["dv"], viewer: .quickLook),
        FileFormat(id: "hls", name: "HLS playlist", category: .video, extensions: ["m3u8"], viewer: nil),
        FileFormat(id: "wtv", name: "Windows TV video", category: .video, extensions: ["wtv"], viewer: nil),

        // MARK: Audio
        FileFormat(id: "mp3", name: "MP3 audio", category: .audio, extensions: ["mp3"], viewer: .quickLook),
        FileFormat(id: "m4a", name: "MPEG-4 audio", category: .audio, extensions: ["m4a", "m4b", "m4r"], viewer: .quickLook),
        FileFormat(id: "aac", name: "AAC audio", category: .audio, extensions: ["aac"], viewer: .quickLook),
        FileFormat(id: "wav", name: "WAV audio", category: .audio, extensions: ["wav", "wave"], viewer: .quickLook),
        FileFormat(id: "flac", name: "FLAC audio", category: .audio, extensions: ["flac"], viewer: .quickLook),
        FileFormat(id: "ogg", name: "Ogg audio", category: .audio, extensions: ["ogg", "oga", "opus"], viewer: .quickLook),
        FileFormat(id: "wma", name: "Windows Media audio", category: .audio, extensions: ["wma"], viewer: .quickLook),
        FileFormat(id: "aiff", name: "AIFF audio", category: .audio, extensions: ["aif", "aiff", "aifc"], viewer: .quickLook),
        FileFormat(id: "ac3", name: "Dolby Digital audio", category: .audio, extensions: ["ac3", "eac3"], viewer: nil),
        FileFormat(id: "amr", name: "AMR audio", category: .audio, extensions: ["amr"], viewer: nil),
        FileFormat(id: "au", name: "AU audio", category: .audio, extensions: ["au", "snd"], viewer: .quickLook),
        FileFormat(id: "caf", name: "Core Audio Format", category: .audio, extensions: ["caf"], viewer: .quickLook),
        FileFormat(id: "wavpack", name: "WavPack audio", category: .audio, extensions: ["wv"], viewer: nil),
        FileFormat(id: "ape", name: "Monkey's Audio", category: .audio, extensions: ["ape", "mpc", "tta", "tak"], viewer: nil),
        FileFormat(id: "dsd", name: "DSD audio", category: .audio, extensions: ["dsf", "dff"], viewer: nil),
        FileFormat(id: "dts", name: "DTS audio", category: .audio, extensions: ["dts"], viewer: nil),
        FileFormat(id: "midi", name: "MIDI audio", category: .audio, extensions: ["mid", "midi"], viewer: .quickLook),
        FileFormat(id: "tracker", name: "Tracker module", category: .audio, extensions: ["mod", "s3m", "xm", "it"], viewer: nil),
        FileFormat(id: "mka", name: "Matroska audio", category: .audio, extensions: ["mka"], viewer: nil),

        // MARK: E-book
        FileFormat(id: "epub", name: "EPUB book", category: .ebook, extensions: ["epub", "kepub"], viewer: nil),
        FileFormat(id: "mobi", name: "Kindle book", category: .ebook, extensions: ["mobi", "azw", "azw4", "prc"], viewer: nil),
        FileFormat(id: "azw3", name: "Kindle AZW3 book", category: .ebook, extensions: ["azw3"], viewer: nil),
        FileFormat(id: "fb2", name: "FictionBook", category: .ebook, extensions: ["fb2"], viewer: nil),
        FileFormat(id: "comic", name: "Comic book archive", category: .ebook, extensions: ["cbz", "cbr", "cb7", "cbt", "cbc"], viewer: nil),
        FileFormat(id: "chm", name: "Compiled help book", category: .ebook, extensions: ["chm", "lit", "lrf", "pml", "snb", "tcr", "oeb"], viewer: nil),
        FileFormat(id: "htmlz", name: "Packed e-book", category: .ebook, extensions: ["htmlz", "txtz"], viewer: nil),

        // MARK: Archive
        FileFormat(id: "zip", name: "ZIP archive", category: .archive, extensions: ["zip", "zipx"], viewer: nil),
        FileFormat(id: "7z", name: "7-Zip archive", category: .archive, extensions: ["7z", "rar", "arj", "lzh", "alz", "egg"], viewer: nil),
        FileFormat(id: "tar", name: "TAR archive", category: .archive, extensions: ["tar"], viewer: nil),
        FileFormat(id: "gzip", name: "Gzip archive", category: .archive, extensions: ["gz", "tgz", "z", "lz"], viewer: nil),
        FileFormat(id: "bzip2", name: "Bzip2 archive", category: .archive, extensions: ["bz", "bz2", "tbz2"], viewer: nil),
        FileFormat(id: "xz", name: "XZ archive", category: .archive, extensions: ["xz", "txz", "lzma"], viewer: nil),
        FileFormat(id: "zstd", name: "Zstandard archive", category: .archive, extensions: ["zst", "tzst"], viewer: nil),
        FileFormat(id: "lz4", name: "LZ4 archive", category: .archive, extensions: ["lz4"], viewer: nil),
        FileFormat(id: "iso", name: "ISO disk image", category: .archive, extensions: ["iso"], viewer: nil),
        FileFormat(id: "disk-image", name: "Disk image", category: .archive, extensions: ["dmg", "img", "vhd", "vhdx"], viewer: nil),
        FileFormat(id: "cab", name: "Cabinet archive", category: .archive, extensions: ["cab", "cpio"], viewer: nil),
        FileFormat(id: "package", name: "Software package", category: .archive, extensions: ["deb", "rpm", "msi", "pkg", "mpkg", "xip", "apk", "aab", "ipa"], viewer: nil),
        FileFormat(id: "java-archive", name: "Java archive", category: .archive, extensions: ["jar", "war", "ear", "aar"], viewer: nil),
        FileFormat(id: "gma", name: "Garry's Mod addon", category: .archive, extensions: ["gma"], viewer: nil),
        FileFormat(id: "bundle", name: "Packed archive", category: .archive, extensions: ["nupkg", "xpi", "crx", "whl", "asar", "vpk", "bsp", "pak"], viewer: nil),
        FileFormat(id: "mac-archive", name: "Classic Mac archive", category: .archive, extensions: ["sit", "sitx", "hqx"], viewer: nil),

        // MARK: Font
        FileFormat(id: "ttf", name: "TrueType font", category: .font, extensions: ["ttf"], viewer: nil),
        FileFormat(id: "ttc", name: "TrueType collection", category: .font, extensions: ["ttc"], viewer: nil),
        FileFormat(id: "otf", name: "OpenType font", category: .font, extensions: ["otf"], viewer: nil),
        FileFormat(id: "woff", name: "Web font", category: .font, extensions: ["woff"], viewer: nil),
        FileFormat(id: "woff2", name: "WOFF2 web font", category: .font, extensions: ["woff2"], viewer: nil),
        FileFormat(id: "legacy-font", name: "Legacy font", category: .font, extensions: ["eot", "fon", "pfb", "pfm", "dfont"], viewer: nil),

        // MARK: CAD
        FileFormat(id: "dwg", name: "AutoCAD drawing", category: .cad, extensions: ["dwg", "dxf", "dgn"], viewer: nil),
        FileFormat(id: "gerber", name: "Gerber PCB file", category: .cad, extensions: ["gbr", "ger", "gtl", "gbl", "gts", "gto", "gko", "drl"], viewer: nil),
        FileFormat(id: "gcode", name: "G-code", category: .cad, extensions: ["gcode", "nc"], viewer: nil),
        FileFormat(id: "cal", name: "CALS raster drawing", category: .cad, extensions: ["cal"], viewer: nil),

        // MARK: 3D
        FileFormat(id: "gltf", name: "glTF model", category: .threeD, extensions: ["glb", "gltf"], viewer: nil),
        FileFormat(id: "stl", name: "STL model", category: .threeD, extensions: ["stl"], viewer: nil),
        FileFormat(id: "obj", name: "OBJ model", category: .threeD, extensions: ["obj"], viewer: nil),
        FileFormat(id: "3mf", name: "3MF model", category: .threeD, extensions: ["3mf"], viewer: nil),
        FileFormat(id: "ply", name: "PLY model", category: .threeD, extensions: ["ply"], viewer: nil),
        FileFormat(id: "fbx", name: "FBX model", category: .threeD, extensions: ["fbx", "3ds", "dae"], viewer: nil),
        FileFormat(id: "usd", name: "USD model", category: .threeD, extensions: ["usd", "usda", "usdc", "usdz"], viewer: .quickLook),
        FileFormat(id: "cad-3d", name: "CAD 3D model", category: .threeD, extensions: ["step", "stp", "iges", "igs", "x3d", "wrl", "vrml", "amf"], viewer: nil),
        FileFormat(id: "authoring-3d", name: "3D authoring file", category: .threeD, extensions: ["blend", "ma", "mb", "lwo", "c4d", "3dm", "skp", "mdl", "smd"], viewer: nil),

        // MARK: Geospatial
        FileFormat(id: "geojson", name: "GeoJSON data", category: .geospatial, extensions: ["geojson", "topojson"], viewer: nil),
        FileFormat(id: "kml", name: "KML placemark", category: .geospatial, extensions: ["kml", "kmz"], viewer: nil),
        FileFormat(id: "gpx", name: "GPS track", category: .geospatial, extensions: ["gpx", "fit", "rtz"], viewer: nil),
        FileFormat(id: "shapefile", name: "Shapefile", category: .geospatial, extensions: ["shp", "shx", "dbf", "prj"], viewer: nil),
        FileFormat(id: "gpkg", name: "GeoPackage", category: .geospatial, extensions: ["gpkg", "osm", "pbf", "geotiff"], viewer: nil),
        FileFormat(id: "raster-geo", name: "Geospatial raster", category: .geospatial, extensions: ["hgt", "dem", "las", "laz"], viewer: nil),

        // MARK: Code and Text
        FileFormat(id: "text", name: "Plain text", category: .code, extensions: ["txt", "text", "log"], viewer: .quickLook),
        FileFormat(id: "markdown", name: "Markdown", category: .code, extensions: ["md", "markdown", "mdx", "rmd"], viewer: .quickLook),
        FileFormat(id: "rst", name: "reStructuredText", category: .code, extensions: ["rst"], viewer: .quickLook),
        FileFormat(id: "latex", name: "LaTeX document", category: .code, extensions: ["tex", "latex"], viewer: .quickLook),
        FileFormat(id: "markup", name: "Markup document", category: .code, extensions: ["adoc", "asciidoc", "org", "bib", "typ"], viewer: .quickLook),
        FileFormat(id: "html", name: "HTML document", category: .code, extensions: ["html", "htm", "xhtml", "mhtml", "mht"], viewer: .quickLook),
        FileFormat(id: "stylesheet", name: "Stylesheet", category: .code, extensions: ["css", "scss", "sass", "less"], viewer: .quickLook),
        FileFormat(id: "javascript", name: "JavaScript", category: .code, extensions: ["js", "mjs", "cjs", "jsx"], viewer: .quickLook),
        FileFormat(id: "typescript", name: "TypeScript", category: .code, extensions: ["ts", "tsx", "mts", "cts"], viewer: .quickLook),
        FileFormat(id: "json", name: "JSON", category: .code, extensions: ["json", "jsonl", "jsonc", "geojsonl"], viewer: .quickLook),
        FileFormat(id: "yaml", name: "YAML", category: .code, extensions: ["yaml", "yml"], viewer: .quickLook),
        FileFormat(id: "toml", name: "TOML", category: .code, extensions: ["toml"], viewer: .quickLook),
        FileFormat(id: "xml", name: "XML", category: .code, extensions: ["xml", "xsl", "xslt", "xsd"], viewer: .quickLook),
        FileFormat(id: "plist", name: "Property list", category: .code, extensions: ["plist"], viewer: .quickLook),
        FileFormat(id: "gpl", name: "GIMP palette", category: .code, extensions: ["gpl"], viewer: .quickLook),
        FileFormat(id: "ase", name: "Adobe Swatch Exchange", category: .other, extensions: ["ase"], viewer: nil),
        FileFormat(id: "act", name: "Photoshop color table", category: .other, extensions: ["act"], viewer: nil),
        FileFormat(id: "fasta", name: "FASTA sequence", category: .code, extensions: ["fa", "fasta", "fna", "faa", "ffn", "frn"], viewer: .quickLook),
        FileFormat(id: "fastq", name: "FASTQ sequence", category: .code, extensions: ["fq", "fastq"], viewer: .quickLook),
        FileFormat(id: "pdb", name: "Protein Data Bank", category: .code, extensions: ["pdb", "ent"], viewer: .quickLook),
        FileFormat(id: "fcpxml", name: "Final Cut Pro XML", category: .code, extensions: ["fcpxml", "fcpxmld"], viewer: .quickLook),
        FileFormat(id: "config", name: "Configuration file", category: .code, extensions: ["ini", "cfg", "conf", "properties", "env", "lock"], viewer: .quickLook),
        FileFormat(id: "shell", name: "Shell script", category: .code, extensions: ["sh", "bash", "zsh", "fish", "bat", "cmd", "ps1"], viewer: .quickLook),
        FileFormat(id: "python", name: "Python source", category: .code, extensions: ["py", "pyw", "pyi"], viewer: .quickLook),
        FileFormat(id: "ruby", name: "Ruby source", category: .code, extensions: ["rb", "rbw"], viewer: .quickLook),
        FileFormat(id: "php", name: "PHP source", category: .code, extensions: ["php"], viewer: .quickLook),
        FileFormat(id: "java", name: "Java source", category: .code, extensions: ["java"], viewer: .quickLook),
        FileFormat(id: "kotlin", name: "Kotlin source", category: .code, extensions: ["kt", "kts"], viewer: .quickLook),
        FileFormat(id: "swift", name: "Swift source", category: .code, extensions: ["swift"], viewer: .quickLook),
        FileFormat(id: "objc", name: "C and Objective-C source", category: .code, extensions: ["m", "mm", "h", "hh", "hpp", "hxx"], viewer: .quickLook),
        FileFormat(id: "c", name: "C and C++ source", category: .code, extensions: ["c", "cc", "cpp", "cxx"], viewer: .quickLook),
        FileFormat(id: "csharp", name: "C# source", category: .code, extensions: ["cs"], viewer: .quickLook),
        FileFormat(id: "go", name: "Go source", category: .code, extensions: ["go"], viewer: .quickLook),
        FileFormat(id: "rust", name: "Rust source", category: .code, extensions: ["rs"], viewer: .quickLook),
        FileFormat(id: "lua", name: "Lua source", category: .code, extensions: ["lua"], viewer: .quickLook),
        FileFormat(id: "perl", name: "Perl source", category: .code, extensions: ["pl", "pm"], viewer: .quickLook),
        FileFormat(id: "r", name: "R source", category: .code, extensions: ["r"], viewer: .quickLook),
        FileFormat(id: "dart", name: "Dart source", category: .code, extensions: ["dart"], viewer: .quickLook),
        FileFormat(id: "scala", name: "Scala source", category: .code, extensions: ["scala"], viewer: .quickLook),
        FileFormat(id: "groovy", name: "Groovy source", category: .code, extensions: ["groovy", "gradle"], viewer: .quickLook),
        FileFormat(id: "sql", name: "SQL source", category: .code, extensions: ["sql"], viewer: .quickLook),
        FileFormat(id: "graphql", name: "GraphQL schema", category: .code, extensions: ["graphql", "gql"], viewer: .quickLook),
        FileFormat(id: "protobuf", name: "Protocol Buffers", category: .code, extensions: ["proto"], viewer: .quickLook),
        FileFormat(id: "notebook", name: "Jupyter notebook", category: .code, extensions: ["ipynb"], viewer: .quickLook),
        FileFormat(id: "web-component", name: "Component source", category: .code, extensions: ["vue", "svelte", "astro"], viewer: .quickLook),
        FileFormat(id: "editor", name: "Editor config", category: .code, extensions: ["vim"], viewer: .quickLook),
        FileFormat(id: "patch", name: "Diff or patch", category: .code, extensions: ["diff", "patch"], viewer: .quickLook),
        FileFormat(id: "srt", name: "SubRip subtitle", category: .code, extensions: ["srt"], viewer: .quickLook),
        FileFormat(id: "vtt", name: "WebVTT subtitle", category: .code, extensions: ["vtt"], viewer: .quickLook),
        FileFormat(id: "ass", name: "ASS subtitle", category: .code, extensions: ["ass"], viewer: .quickLook),
        FileFormat(id: "subtitle", name: "Subtitle", category: .code, extensions: ["ssa", "lrc", "ttml", "sub"], viewer: .quickLook),

        // MARK: Other
        FileFormat(id: "executable", name: "Executable", category: .other, extensions: ["exe", "dll", "so", "dylib", "bin", "com", "appimage"], viewer: nil),
        FileFormat(id: "object", name: "Object or bytecode", category: .other, extensions: ["o", "a", "class", "pyc", "pyo", "wasm"], viewer: nil),
        FileFormat(id: "database", name: "Database", category: .other, extensions: ["db", "sqlite", "sqlite3", "mdb", "accdb", "kdbx"], viewer: nil),
        FileFormat(id: "data", name: "Binary data", category: .other, extensions: ["dat", "torrent"], viewer: nil),
        FileFormat(id: "system", name: "System file", category: .other, extensions: ["sys", "drv", "reg", "bak", "tmp", "old"], viewer: nil),
        FileFormat(id: "p7m", name: "Signed MIME message", category: .other, extensions: ["p7m"], viewer: nil),
        FileFormat(id: "word-backup", name: "Word backup", category: .document, extensions: ["wbk"], viewer: nil),
        FileFormat(id: "live-photo", name: "Live Photo package", category: .other, extensions: ["livp", "insp"], viewer: nil),
        FileFormat(id: "texture", name: "Texture image", category: .other, extensions: ["dds", "ktx", "ktx2", "pvr", "astc"], viewer: nil),
        FileFormat(id: "animated-image", name: "Animated image", category: .other, extensions: ["ani", "mng"], viewer: nil),
        FileFormat(id: "shortcut", name: "Shortcut or alias", category: .other, extensions: ["lnk", "url", "webloc", "desktop"], viewer: nil),
        FileFormat(id: "calendar", name: "Calendar or contact", category: .other, extensions: ["ics", "vcf", "vcard"], viewer: nil),
        FileFormat(id: "playlist", name: "Playlist", category: .other, extensions: ["m3u", "pls", "xspf"], viewer: nil),
        FileFormat(id: "mail", name: "Mail archive", category: .other, extensions: ["msg", "mbox", "pst"], viewer: nil),
    ]

    private static let index: [String: FileFormat] = {
        var table: [String: FileFormat] = [:]
        for format in formats {
            for ext in format.extensions {
                table[ext.lowercased()] = format
            }
        }
        return table
    }()

    /// Extensions that appear more than once in the catalogue, in table order.
    /// This is always empty; the unit tests guard it.
    public static var duplicateExtensions: [String] {
        var seen: Set<String> = []
        var duplicates: [String] = []
        for format in formats {
            for ext in format.extensions {
                let normalized = ext.lowercased()
                if seen.contains(normalized) {
                    duplicates.append(normalized)
                } else {
                    seen.insert(normalized)
                }
            }
        }
        return duplicates
    }

    /// The catalogue entry for an extension. Accepts "PNG", ".png" or "png".
    public static func format(forExtension ext: String) -> FileFormat? {
        var normalized = ext.lowercased()
        while normalized.hasPrefix(".") {
            normalized.removeFirst()
        }
        guard !normalized.isEmpty else { return nil }
        return index[normalized]
    }

    /// The catalogue entry with a stable format id, such as "jpeg" or "text".
    public static func format(forID id: String) -> FileFormat? {
        formats.first { $0.id == id }
    }

    /// The catalogue entry for a file name. The last dot segment decides.
    public static func format(forFileName name: String) -> FileFormat? {
        guard let ext = fileExtension(ofFileName: name) else { return nil }
        return index[ext]
    }

    /// The catalogue entry for a file URL. The URL is not read from disk.
    public static func format(for url: URL) -> FileFormat? {
        format(forFileName: url.lastPathComponent)
    }

    public static func format(forCategory category: FileCategory) -> [FileFormat] {
        formats.filter { $0.category == category }
    }

    public static func extensions(for category: FileCategory) -> [String] {
        format(forCategory: category).flatMap(\.extensions)
    }

    /// Returns the lowercase extension of a file name, or `nil` when the name
    /// has none. A leading dot belongs to the name, so ".gitignore" and
    /// ".bashrc" have no extension. "archive.tar.gz" returns "gz".
    public static func fileExtension(ofFileName name: String) -> String? {
        guard !name.isEmpty else { return nil }
        let start = name.index(name.startIndex, offsetBy: 1)
        guard let dot = name[start...].lastIndex(of: ".") else { return nil }
        let ext = name[name.index(after: dot)...]
        guard !ext.isEmpty else { return nil }
        return ext.lowercased()
    }
}
