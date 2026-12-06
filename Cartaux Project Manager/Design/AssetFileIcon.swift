//
//  AssetFileIcon.swift
//  Cartaux Project Manager
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - FEATURE „Passende Symbole je Dateiformat" (2026-09-29)
//
// ANFORDERUNG (Nutzerwunsch):
// 1. Nicht mehr JEDE Datei mit demselben `doc.fill`-Symbol zeigen – jede
//    gängige (und möglichst auch jede besondere) Dateiendung bekommt ein
//    PASSENDES Symbol.
// 2. Wo es ein Programm gibt, mit dem man die Datei öffnet (Photoshop,
//    After Effects, Premiere Pro, Blender, Cinema 4D, Word, Excel …), soll
//    sogar DESSEN Icon erscheinen.
// 3. Für Bilder und Videos reicht je EIN Bild-/Video-Symbol MIT der
//    Dateierweiterung darin – gut erkennbar auch aus der Entfernung.
//
// WARUM ZWEI WEGE (und nicht nur einer):
//
// a) FÜR BILDER/VIDEO/AUDIO & ALLES OHNE „AUTOREN-APP" → EIGENES BADGE.
//    Eine `.mp4` wird von `mpv`, `.png` von `qView` „geöffnet" – das sind
//    reine ABSPIELER/ANZEIGER. Deren App-Icon sagt über den Dateityp
//    nichts aus (und wäre aus der Entfernung nur ein weiteres buntes
//    Quadrat). Deshalb hier ein eigenes, farbiges Badge: Familienfarbe
//    (Video = violett, Bild = grün, Audio = pink …) + Familien-Symbol +
//    Erweiterung. Die FARBE trägt die Erkennung aus der Entfernung, der
//    Text die Genauigkeit.
//
// b) FÜR AUTOREN-PROGRAMME → DAS ECHTE APP-ICON.
//    Bei `.psd`, `.aep`, `.prproj`, `.blend`, `.c4d`, `.docx` … ist das
//    Icon des zuständigen Programms das eindeutigste Signal überhaupt –
//    man erkennt Photoshop/After Effects/Blender sofort wieder.
//    Das Icon wird zur Laufzeit vom System geholt (`NSWorkspace`), es
//    wird also KEIN fremdes Logo mitgeliefert und keines gepflegt.
//
//    ⚠️ Die Erlaubnisliste (`appIconRules`) ist nötig, weil macOS für
//    viele Typen irgendeinen SYSTEM-Betrachter als „zuständig" meldet
//    (`.fbx`/`.glb` → Vorschau, `.obj`/`.stl` → Xcode, `.txt` →
//    TextEdit). Deren Icon wäre irreführend: eine `.obj`-Datei ist kein
//    Xcode-Projekt. Es wird also nur dann das App-Icon gezeigt, wenn die
//    zuständige App eine echte AUTOREN-App FÜR DIESE FAMILIE ist.
//
//    AUSNAHME BILD/VIDEO/AUDIO: Diese drei Familien bekommen IMMER das
//    Badge, nie ein App-Icon – auch dann, wenn ein Schnittprogramm der
//    Standard-Öffner ist. Grund: Der Wunsch war ausdrücklich „ein Video-/
//    Bild-Symbol mit der Erweiterung darin", und nur das Badge sagt
//    etwas über das FORMAT aus (das App-Icon nur über das Programm).
//    Deshalb steht `.image`/`.video`/`.audio` in keiner Regel.
//
// WICHTIG FÜR SPÄTER: Beide Wege sind reine Anzeige. Das Modell
// (`ProjectAsset`) bleibt unberührt; die Zuordnung hängt – genau wie
// `isZipArchive` – nur an `pathOrURL`.

// MARK: - Familien

/// Grobe Verwandtschaft einer Dateiendung. Bestimmt Symbol, Farbe und
/// (zusammen mit der zuständigen App) die Frage, ob das echte App-Icon
/// gezeigt werden darf.
enum AssetFileFamily: Hashable {
    case image
    case video
    case audio
    case archive
    case design      // Bildbearbeitung/Layout (psd, indd, sketch …)
    case vector      // Vektor (ai, eps, svg, dwg …)
    case motion      // Schnitt/Animation/Compositing (prproj, aep, drp …)
    case threeD      // 3D (blend, c4d, fbx, obj, usd …)
    case document
    case sheet
    case slides
    case subtitle    // Untertitel (srt, vtt, ass …) – eigener Fall, weil in
                     // einem Schnittprogramm-Projektordner allgegenwärtig
    case code
    case font
    case other

    /// Farbverlauf des Badges (oben → unten).
    ///
    /// Die Farben sind ABSICHTLICH fest und nicht aus der System-/Akzent-
    /// farbe abgeleitet: Nur eine immer gleiche Farbe pro Familie ist
    /// wiedererkennbar. Der Kontrast zur Schrift ist in jeder Familie
    /// ausreichend (weiße Schrift auf mitteldunklem Verlauf), weil beide
    /// Verlaufsfarben bewusst dunkel genug gewählt sind.
    var gradientColors: (Color, Color) {
        switch self {
        case .image:    return (Color(red: 0.20, green: 0.72, blue: 0.58),
                                Color(red: 0.07, green: 0.49, blue: 0.45))
        case .video:    return (Color(red: 0.47, green: 0.36, blue: 0.96),
                                Color(red: 0.30, green: 0.20, blue: 0.80))
        case .audio:    return (Color(red: 0.95, green: 0.35, blue: 0.58),
                                Color(red: 0.78, green: 0.16, blue: 0.42))
        case .archive:  return (Color(red: 0.95, green: 0.66, blue: 0.20),
                                Color(red: 0.82, green: 0.45, blue: 0.06))
        case .design:   return (Color(red: 0.20, green: 0.52, blue: 0.95),
                                Color(red: 0.09, green: 0.31, blue: 0.78))
        case .vector:   return (Color(red: 0.36, green: 0.63, blue: 0.86),
                                Color(red: 0.17, green: 0.41, blue: 0.67))
        case .motion:   return (Color(red: 0.64, green: 0.29, blue: 0.88),
                                Color(red: 0.43, green: 0.13, blue: 0.65))
        case .threeD:   return (Color(red: 0.98, green: 0.53, blue: 0.22),
                                Color(red: 0.85, green: 0.30, blue: 0.09))
        case .document: return (Color(red: 0.55, green: 0.60, blue: 0.68),
                                Color(red: 0.35, green: 0.40, blue: 0.48))
        case .sheet:    return (Color(red: 0.30, green: 0.70, blue: 0.32),
                                Color(red: 0.13, green: 0.50, blue: 0.22))
        case .slides:   return (Color(red: 0.96, green: 0.46, blue: 0.24),
                                Color(red: 0.82, green: 0.26, blue: 0.13))
        case .subtitle: return (Color(red: 0.18, green: 0.68, blue: 0.76),
                                Color(red: 0.06, green: 0.46, blue: 0.56))
        case .code:     return (Color(red: 0.36, green: 0.40, blue: 0.47),
                                Color(red: 0.19, green: 0.23, blue: 0.29))
        case .font:     return (Color(red: 0.66, green: 0.44, blue: 0.93),
                                Color(red: 0.46, green: 0.24, blue: 0.80))
        case .other:    return (Color(red: 0.60, green: 0.63, blue: 0.68),
                                Color(red: 0.41, green: 0.44, blue: 0.50))
        }
    }

    /// SF-Symbol, das die Familie auf den ersten Blick erkennbar macht.
    var symbolName: String {
        switch self {
        case .image:    return "photo"
        case .video:    return "film"
        case .audio:    return "waveform"
        case .archive:  return "archivebox"
        case .design:   return "square.on.circle"
        case .vector:   return "scribble"
        case .motion:   return "wand.and.stars"
        case .threeD:   return "cube"
        case .document: return "doc.text"
        case .sheet:    return "tablecells"
        case .slides:   return "rectangle.on.rectangle"
        case .subtitle: return "captions.bubble"
        case .code:     return "chevron.left.forwardslash.chevron.right"
        case .font:     return "textformat"
        case .other:    return "doc"
        }
    }
}

// MARK: - Zuordnung Endung → Familie / Beschriftung

enum AssetFileFormat {

    /// Familie einer Dateiendung (ohne Punkt, egal ob groß/klein).
    ///
    /// Die Listen sind bewusst SEHR ausführlich: Der Wunsch war
    /// ausdrücklich, nicht nur die Allerweltsendungen abzudecken, sondern
    /// auch besondere Formate (Kamera-RAW wie `.braw`/`.r3d`/`.crm`,
    /// 3D-Formate wie `.usdz`/`.abc`/`.3dm`, Paint-Programme wie `.kra`/
    /// `.procreate`/`.clip`, Untertitel wie `.srt`/`.ass`, …).
    /// Unbekanntes landet in `.other` und bekommt immer noch ein Badge mit
    /// seiner Endung – es gibt also keinen Fall ohne Symbol mehr.
    static func family(for fileExtension: String) -> AssetFileFamily {
        switch fileExtension {
        // MARK: Bilder (inkl. Kamera-RAW)
        case "png", "jpg", "jpeg", "jpe", "jfif", "jif", "gif", "webp",
             "heic", "heif", "avif", "jxl", "jp2", "j2k", "jpf", "jpx",
             "tif", "tiff", "bmp", "dib", "ico", "icns", "exr", "hdr",
             "tga", "targa", "dds", "ktx", "qoi", "ppm", "pgm", "pbm",
             "pnm", "xbm", "xpm", "fits", "fit",
             // Kamera-RAW
             "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2",
             "raf", "rw2", "rwl", "orf", "srw", "pef", "ptx", "raw", "3fr",
             "erf", "mef", "mos", "mrw", "x3f", "iiq", "rwz", "kdc", "dcr":
            return .image

        // MARK: Videos (inkl. Kamera-/Schnittformate)
        case "mp4", "m4v", "mov", "qt", "mkv", "avi", "divx", "mpg",
             "mpeg", "mpe", "m2v", "m2ts", "mts", "mxf", "webm", "flv",
             "wmv", "asf", "ogv", "vob", "3gp", "3g2", "ts", "insv",
             "mp4v", "vro", "mod", "tod", "m4s",
             // Kamera-RAW-Videoformate
             "braw", "r3d", "ari", "arx", "crm", "rmd", "rcd":
            return .video

        // MARK: Audio
        case "wav", "wave", "bwf", "mp3", "m4a", "m4b", "aac", "aiff",
             "aif", "aifc", "flac", "ogg", "oga", "opus", "wma", "caf",
             "sd2", "rx2", "au", "snd", "mid", "midi", "ra", "amr", "ape",
             "dsf", "dff", "mp2", "ac3", "dts", "mka", "sf2", "sfz":
            return .audio

        // MARK: Archive
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz",
             "tbz2", "xz", "txz", "lz", "lzma", "lz4", "zst", "zstd",
             "sit", "sitx", "dmg", "iso", "pkg", "mpkg", "xip", "deb",
             "rpm", "apk", "jar", "war", "arj", "lha", "lzh", "z", "cpgz",
             "cbz", "cbr", "cb7", "cbt":
            return .archive

        // MARK: Bildbearbeitung / Layout
        case "psd", "psb", "psdt", "indd", "indb", "indt", "indl", "idml",
             "idap", "afphoto", "afpub", "sketch", "xd", "procreate",
             "clip", "kra", "ora", "pdn", "sai", "sai2", "xcf", "mypaint",
             "artrage", "rebelle", "gpr", "cpt", "pfi", "bcf", "tvpp",
             "pzz", "sut":
            return .design

        // MARK: Vektor
        case "ai", "ait", "eps", "epsf", "epsi", "svg", "svgz", "dxf",
             "dwg", "dwf", "cdr", "cmx", "fh", "fh4", "fh5", "fh7", "fh8",
             "fh9", "fh10", "fh11", "vsd", "vsdx", "drawio", "emf", "wmf":
            return .vector

        // MARK: Schnitt / Animation / Compositing (Projektdateien)
        case "aep", "aepx", "aet", "aes", "aex", "prproj", "prtl",
             "plproj", "mogrt", "peg", "veg", "vf", "vproj", "kdenlive",
             "mlt", "drp", "drt", "fcpxml", "fcpx", "fcpbundle", "imovieproject",
             "motn", "comp", "nk", "aaf", "edl", "omf", "cdc", "cprj",
             "spprj", "pz2", "veg2":
            return .motion

        // MARK: 3D
        case "blend", "blend1", "blend2", "bl1", "fbx", "obj", "mtl",
             "stl", "ply", "glb", "gltf", "usd", "usda", "usdc", "usdz",
             "usdnc", "abc", "alembic", "c4d", "skp", "skb", "max", "mb",
             "ma", "ml", "hip", "hipnc", "hiplc", "hda", "otl", "spp",
             "sppr", "ztl", "zpr", "zbr", "zsc", "3ds", "dae", "x3d",
             "x3dv", "x3db", "wrl", "vrml", "step", "stp", "stpz", "iges",
             "igs", "ifc", "f3d", "sldprt", "sldasm", "slddrw", "catpart",
             "catproduct", "catdrawing", "prt", "asm", "ipt", "iam", "3dm",
             "3dmbak", "lwo", "lws", "lw", "uasset", "umap", "uproject",
             "vox", "vox2", "unity", "spm", "magicavoxel":
            return .threeD

        // MARK: Dokumente
        case "pdf", "doc", "docx", "docm", "dot", "dotx", "dotm", "rtf",
             "rtfd", "txt", "text", "md", "markdown", "mdx", "rst", "pages",
             "odt", "ott", "wpd", "wps", "hwp", "hwpx", "abw", "sdw",
             "epub", "mobi", "azw", "azw3", "djvu", "tex", "ltx", "bib",
             "log", "me", "readme", "ps", "msg", "eml", "ics",
             "note", "onenote", "gdoc":
            return .document

        // MARK: Tabellen
        case "xls", "xlsx", "xlsm", "xlsb", "xlt", "xltx", "xltm",
             "numbers", "ods", "ots", "csv", "tsv", "dif", "gnumeric",
             "gsheet", "et", "123", "wk1", "wk3", "wk4", "wq1":
            return .sheet

        // MARK: Präsentationen
        case "ppt", "pptx", "pptm", "pps", "ppsx", "ppsm", "pot", "potx",
             "potm", "key", "keynote", "odp", "otp", "gslides", "pez",
             "shw", "sdd", "sxi":
            return .slides

        // MARK: Untertitel
        case "srt", "vtt", "ass", "ssa", "sub", "sbv", "ttml", "dfxp",
             "smi", "sami", "lrc", "itt":
            return .subtitle

        // MARK: Code / Konfiguration / Shader
        //
        // ⚠️ VIER ENDUNGEN SIND HIER BEWUSST NICHT AUFGEFÜHRT, weil sie
        // weiter oben schon vergeben sind und die erste Zuordnung gewinnt:
        // `.ts` (MPEG-Transportstream statt TypeScript), `.rmd` (RED-Kamera
        // statt R-Markdown), `.ptx` (Pentax-RAW statt NVIDIA-PTX) und
        // `.asm` (SolidWorks-Baugruppe statt Assembler). In einem Projekt-
        // ordner für Foto/Film/3D ist jeweils die Mediendatei gemeint – das
        // Badge soll den Inhalt beschreiben, den man dort erwartet.
        case "swift", "m", "mm", "h", "hpp", "hh", "hxx", "c", "cc",
             "cpp", "cxx", "c++", "cs", "java", "class", "kt", "kts",
             "scala", "sc", "groovy", "gradle", "go", "rs", "rb", "rbw",
             "gemspec", "rake", "php", "phtml", "py", "pyw", "pyi", "pyc",
             "ipynb", "js", "mjs", "cjs", "jsx", "tsx", "coffee",
             "dart", "lua", "pl", "pm", "pod", "r", "jl", "hs",
             "lhs", "nim", "zig", "v", "vh", "sv", "svh", "vhd", "vhdl",
             "elm", "ex", "exs", "erl", "hrl", "clj", "cljs", "cljc",
             "fs", "fsx", "fsi", "vb", "vbs", "pas", "pp", "s",
             "sh", "zsh", "bash", "fish", "ps1", "psm1", "bat", "cmd",
             "ahk", "applescript", "scpt", "tcl", "awk", "sed", "sql",
             "json", "jsonc", "json5", "geojson", "yaml", "yml", "toml",
             "ini", "cfg", "conf", "config", "env", "properties", "plist",
             "entitlements", "xcconfig", "pbxproj", "xcodeproj", "xcworkspace",
             "cmake", "mk", "makefile", "dockerfile", "containerfile",
             "gitignore", "gitattributes", "gitmodules", "editorconfig",
             "patch", "diff", "html", "htm", "xhtml", "shtml", "css",
             "scss", "sass", "less", "styl", "vue", "svelte", "astro",
             "hbs", "handlebars", "ejs", "pug", "jade", "twig", "liquid",
             "njk", "proto", "graphql", "gql", "thrift", "wasm", "wat",
             "cu", "cuh", "glsl", "hlsl", "vert", "frag", "geom",
             "tesc", "tese", "shader", "metal", "msl", "mlmodel",
             "onnx", "pb", "tflite", "safetensors", "ckpt", "pkl", "npy",
             "npz", "h5", "parquet", "arrow", "sqlite", "db", "realm",
             "strings", "stringsdict", "xib", "storyboard",
             "nib", "res", "rc", "idl", "def":
            return .code

        // MARK: Schriften
        case "ttf", "ttc", "otf", "otc", "woff", "woff2", "eot", "pfb",
             "pfm", "afm", "dfont", "suit", "bdf", "pcf", "fon", "fnt",
             "sfnt", "glyphs", "ufo", "vfb", "tx", "pk", "acfm", "amfm":
            return .font

        default:
            return .other
        }
    }

    /// Kurze Beschriftung für das Badge.
    ///
    /// Normalerweise ist das einfach die großgeschriebene Erweiterung. Für
    /// lange Endungen (`.entitlements`, `.gitattributes`, `.catproduct`, …)
    /// wäre das im 18-pt-Quadrat aber unlesbar klein, deshalb gibt es für
    /// die wichtigsten eine feste Kurzform. Alles, was danach noch länger
    /// als `maximumLabelLength` ist, wird abgeschnitten (das zweite
    /// Sicherheitsnetz für Endungen, die hier niemand vorhergesehen hat).
    private static let shortForms: [String: String] = [
        // Bildbearbeitung / Layout
        "afphoto": "AFP", "afdesign": "AFD", "afpub": "AFB",
        "procreate": "PROC", "mypaint": "MYPT", "artrage": "ART",
        "rebelle": "REB", "kdenlive": "KDEN", "imovieproject": "iMOV",
        "fcpbundle": "FCP", "sldprt": "SLD", "sldasm": "SLD",
        "slddrw": "SLD", "catpart": "CAT", "catproduct": "CAT",
        "catdrawing": "CAT", "magicavoxel": "MAGV", "3dmbak": "3DM",
        "uproject": "UPROJ", "uasset": "UASS", "alembic": "ABC",
        "entitlements": "ENT", "gitattributes": "GIT",
        "gitignore": "GIT", "gitmodules": "GIT", "editorconfig": "EDC",
        "dockerfile": "DOCK", "containerfile": "CONT", "makefile": "MK",
        "xcodeproj": "XCODE", "xcworkspace": "XCODE", "pbxproj": "PBX",
        "xcconfig": "XCC", "safetensors": "SAFE", "applescript": "SCPT",
        "storyboard": "STORY", "stringsdict": "STR", "graphql": "GQL",
        "handlebars": "HBS", "properties": "PROP", "gnumeric": "GNU",
        "onenote": "NOTE", "markdown": "MD", "jsonc": "JSON",
        "json5": "JSON", "geojson": "GEO", "readme": "TXT",
        "powerpoint": "PPT", "hipnc": "HIP", "hiplc": "HIP",
        "blend1": "BLEND", "blend2": "BLEND", "bl1": "BLEND",
        "aepx": "AEP", "potx": "PPT", "potm": "PPT", "pptm": "PPT",
        "ppsm": "PPT", "xlsb": "XLS", "xltx": "XLS", "xltm": "XLS",
        "docm": "DOC", "dotx": "DOC", "dotm": "DOC", "psdt": "PSD",
        "gslides": "SLIDES", "gsheet": "SHEET", "gdoc": "DOC",
        "svgz": "SVG"
    ]

    static func badgeLabel(for fileExtension: String) -> String {
        if let short = shortForms[fileExtension] { return short }
        let upper = fileExtension.uppercased()
        return upper.count > maximumLabelLength ? String(upper.prefix(maximumLabelLength)) : upper
    }

    /// Längste Beschriftung, die im Badge noch lesbar ist (siehe
    /// `badgeLabel(for:)`). Bei 18 pt passen ca. 5 Zeichen in 6-pt-Schrift;
    /// `minimumScaleFactor` fängt den Rest ab.
    private static let maximumLabelLength = 5
}

// MARK: - Erlaubte Autoren-Apps

/// Welche App darf ihr Icon für welche Familie beisteuern?
///
/// Zwei Bedingungen zusammen: die zuständige App passt zum
/// Bundle-ID-Präfix UND die Familie passt zur App. Das verhindert genau
/// die Fälle, in denen macOS für einen Typ irgendeinen System-Betrachter
/// als „zuständig" meldet (`.obj` → Xcode, `.fbx` → Vorschau) und
/// verhindert auch, dass z.B. das Word-Icon bei einer Excel-Datei landet.
private struct AssetAppIconRule {
    let bundleIDPrefix: String
    let families: Set<AssetFileFamily>
}

private let assetAppIconRules: [AssetAppIconRule] = [
    // Adobe
    AssetAppIconRule(bundleIDPrefix: "com.adobe.photoshop", families: [.design]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.illustrator", families: [.vector, .design]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.indesign", families: [.design, .document]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.aftereffects", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.premierepro", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.acrobat", families: [.document]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.animate", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.adobe.dreamweaver", families: [.code]),
    // 3D
    AssetAppIconRule(bundleIDPrefix: "org.blenderfoundation.blender", families: [.threeD]),
    AssetAppIconRule(bundleIDPrefix: "net.maxon", families: [.threeD, .motion]),
    AssetAppIconRule(bundleIDPrefix: "com.autodesk", families: [.threeD, .motion, .vector]),
    AssetAppIconRule(bundleIDPrefix: "com.sketchup", families: [.threeD]),
    AssetAppIconRule(bundleIDPrefix: "com.sidefx", families: [.threeD]),
    AssetAppIconRule(bundleIDPrefix: "com.pixologic", families: [.threeD]),
    AssetAppIconRule(bundleIDPrefix: "com.luxology", families: [.threeD]),
    AssetAppIconRule(bundleIDPrefix: "com.mcneel.rhinoceros", families: [.threeD]),
    // Film / Ton
    AssetAppIconRule(bundleIDPrefix: "com.blackmagic-design", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.thefoundry", families: [.motion, .threeD]),
    AssetAppIconRule(bundleIDPrefix: "com.avid", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.finalcut", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.motion", families: [.motion]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.imovie", families: [.motion]),
    // Grafik (nicht-Adobe)
    AssetAppIconRule(bundleIDPrefix: "com.seriflabs", families: [.design, .vector]),
    AssetAppIconRule(bundleIDPrefix: "com.bohemiancoding", families: [.design, .vector]),
    AssetAppIconRule(bundleIDPrefix: "com.figma", families: [.design, .vector]),
    AssetAppIconRule(bundleIDPrefix: "com.corel", families: [.vector, .design]),
    // Büro / iWork
    AssetAppIconRule(bundleIDPrefix: "com.microsoft.word", families: [.document]),
    AssetAppIconRule(bundleIDPrefix: "com.microsoft.excel", families: [.sheet]),
    AssetAppIconRule(bundleIDPrefix: "com.microsoft.powerpoint", families: [.slides]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.iwork.pages", families: [.document]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.iwork.numbers", families: [.sheet]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.iwork.keynote", families: [.slides]),
    // Entwicklung
    AssetAppIconRule(bundleIDPrefix: "com.apple.dt.xcode", families: [.code]),
    AssetAppIconRule(bundleIDPrefix: "com.microsoft.vscode", families: [.code]),
    AssetAppIconRule(bundleIDPrefix: "com.apple.interfacebuilder", families: [.code])
]

// MARK: - Zwischenspeicher für die App-Icons

/// LaunchServices and icon reads never run during SwiftUI layout. Requests
/// for the same extension share one task, including negative results.
@MainActor
final class AssetAppIconCache {
    static let shared = AssetAppIconCache()
    private var icons: [String: NSImage] = [:]
    private var decided: Set<String> = []
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private let lookup: @Sendable (String, [String]) -> NSImage?

    init(lookup: @escaping @Sendable (String, [String]) -> NSImage? = AssetAppIconCache.lookup) {
        self.lookup = lookup
    }

    /// Memory-only: safe to call from a view body.
    func cachedIcon(forExtension fileExtension: String) -> NSImage? {
        icons[fileExtension.lowercased()]
    }

    func icon(forExtension fileExtension: String) async -> NSImage? {
        let key = fileExtension.lowercased()
        if decided.contains(key) { return icons[key] }
        if let pending = inFlight[key] { return await pending.value }
        let family = AssetFileFormat.family(for: key)
        let prefixes = assetAppIconRules.filter { $0.families.contains(family) }.map(\.bundleIDPrefix)
        guard !key.isEmpty, !prefixes.isEmpty else {
            // Images/audio/video always use a badge; never query LaunchServices.
            decided.insert(key)
            return nil
        }
        let lookup = self.lookup
        let pending = Task<NSImage?, Never> {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: lookup(key, prefixes))
                }
            }
        }
        inFlight[key] = pending
        let image = await pending.value
        icons[key] = image
        decided.insert(key)
        inFlight[key] = nil
        return image
    }

    func preload(assets: [ProjectAsset]) async {
        var extensions: Set<String> = []
        func collect(_ assets: [ProjectAsset]) {
            for asset in assets {
                if asset.type == .file { extensions.insert(asset.fileExtension) }
                if let children = asset.children { collect(children) }
            }
        }
        collect(assets)
        for fileExtension in extensions.sorted() {
            guard !Task.isCancelled else { return }
            _ = await icon(forExtension: fileExtension)
        }
    }

    nonisolated private static func lookup(fileExtension: String, allowedPrefixes: [String]) -> NSImage? {
        guard let type = UTType(filenameExtension: fileExtension),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: type),
              let bundleID = Bundle(url: appURL)?.bundleIdentifier?.lowercased(),
              allowedPrefixes.contains(where: { bundleID.hasPrefix($0) })
        else { return nil }
        return NSWorkspace.shared.icon(forFile: appURL.path).copy() as? NSImage
    }
}

// MARK: - Das Symbol selbst

/// Das Symbol einer Datei-Kachel (und der Detailkarte).
///
/// Drei mögliche Darstellungen, in dieser Reihenfolge:
/// 1. `.zip` → das vorhandene, goldene ZIP-Bild (`Assets.xcassets/ZIP`) –
///    ein ZIP soll überall gleich aussehen (die Kachel in der Asset-Fläche
///    benutzt dieselbe Grafik, siehe `AssetItemView.isZipFile`).
/// 2. Ein Autoren-Programm ist zuständig → dessen echtes App-Icon.
/// 3. Sonst → das farbige Badge dieser Familie (Symbol + Erweiterung).
///
/// Das Symbol ist IMMER quadratisch und `size` pt groß; die Breitenrechnung
/// der Kacheln (`ProjectDetailView.assetTileWidth`) verlässt sich darauf
/// (feste 18 pt, siehe dort).
struct AssetFileIcon: View {

    /// Die Dateiendung OHNE Punkt (Groß-/Kleinschreibung egal).
    let fileExtension: String
    @Environment(\.displayScale) private var displayScale
    @State private var loadedIcon: NSImage?
    @State private var loadedExtension: String?

    /// Kantenlänge. 18 pt in der Kachel, größer in der Detailkarte.
    var size: CGFloat = AssetFileIcon.defaultSize

    /// Standardgröße in der Asset-Kachel – identisch zur Breite, die
    /// `ProjectDetailView.assetTileWidth(title:symbolName:hasChevron:)` für
    /// ein Symbol ohne Namen annimmt (dort `nil` → 18 pt).
    static let defaultSize: CGFloat = 18

    /// Bequemer Weg für Aufrufer, die nur einen Dateinamen haben
    /// (z. B. den Platzhalter einer noch laufenden Export-Datei).
    init(fileName: String, size: CGFloat = AssetFileIcon.defaultSize) {
        self.fileExtension = (fileName as NSString).pathExtension.lowercased()
        self.size = size
    }

    init(fileExtension: String, size: CGFloat = AssetFileIcon.defaultSize) {
        self.fileExtension = fileExtension.lowercased()
        self.size = size
    }

    var body: some View {
        Group {
            if fileExtension == "zip" {
                Image("ZIP")
                    .smoothlyScaled()
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else if let appIcon = (loadedExtension == fileExtension ? loadedIcon : nil)
                ?? AssetAppIconCache.shared.cachedIcon(forExtension: fileExtension) {
                Image(nsImage: appIcon)
                    .smoothlyScaled()
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    // App-Icons bringen systembedingt einen transparenten
                    // Rand mit (das eigentliche Symbol füllt nur ~80 % der
                    // Quadratfläche). Ohne diesen Ausgleich wirken sie
                    // sichtbar kleiner als die Badges daneben.
                    .scaleEffect(1.1)
            } else if let bitmap = badgeBitmap {
                Image(bitmap, scale: displayScale,
                      label: Text(fileExtension.isEmpty ? "Datei" : AssetFileFormat.badgeLabel(for: fileExtension)))
            } else {
                badge
            }
        }
        // Die Kachel-Ausrichtung erwartet IMMER ein Quadrat dieser Größe,
        // egal welcher der drei Zweige greift.
        .frame(width: size, height: size)
        .task(id: fileExtension) {
            guard fileExtension != "zip" else { return }
            let icon = await AssetAppIconCache.shared.icon(forExtension: fileExtension)
            guard !Task.isCancelled else { return }
            if let icon {
                loadedIcon = icon
                loadedExtension = fileExtension
            }
        }
    }

    // A project commonly shows the same format dozens of times. Keep its
    // small, fixed-colour badge at the target display resolution.
    @MainActor private static let badges: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 4 * 1024 * 1024
        cache.countLimit = 256
        return cache
    }()

    private var badgeBitmap: CGImage? {
        let key = "\(fileExtension)|\(size)|\(displayScale)" as NSString
        if let cached = Self.badges.object(forKey: key) { return cached }
        let renderer = ImageRenderer(content: badge)
        renderer.scale = displayScale
        guard let image = renderer.cgImage else { return nil }
        Self.badges.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Das farbige Badge: Familien-Symbol oben, Erweiterung unten.
    private var badge: some View {
        let family = AssetFileFormat.family(for: fileExtension)
        let label = AssetFileFormat.badgeLabel(for: fileExtension)
        let (top, bottom) = family.gradientColors

        return VStack(spacing: -1) {
            Image(systemName: family.symbolName)
                .font(.system(size: size * 0.47, weight: .bold))
            // Ohne Endung bleibt nur das Symbol stehen (z. B. bei Dateien
            // ohne Punkt im Namen) – ein leeres Textfeld würde das Symbol
            // aus der Mitte schieben.
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: size * 0.31, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(
            RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                .fill(LinearGradient(colors: [top, bottom],
                                    startPoint: .top,
                                    endPoint: .bottom))
        )
    }
}
