use epub::doc::EpubDoc;
use std::fs;
use std::io::{Cursor, Read, Seek};
use std::path::Path;
use zip::ZipArchive;

#[derive(Debug, Clone)]
pub struct EpubChapter {
    pub name: String,
    pub content: String,
    pub path: String,
}

#[derive(Debug, Clone)]
pub struct EpubResource {
    pub name: String,
    pub content: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct EpubNovel {
    pub name: String,
    pub cover: Option<Vec<u8>>,
    pub summary: Option<String>,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub chapters: Vec<EpubChapter>,
    pub images: Vec<EpubResource>,
    pub stylesheets: Vec<EpubResource>,
}

pub fn parse_epub_from_path(epub_path: String, full_data: bool) -> Result<EpubNovel, String> {
    let path = Path::new(&epub_path);

    if !path.exists() {
        return Err(format!("EPUB file not found: {}", epub_path));
    }

    // Open EPUB file
    let mut doc = EpubDoc::new(&epub_path).map_err(|e| format!("Failed to open EPUB: {}", e))?;

    // Parse using common logic
    parse_epub_with_doc(&mut doc, Some(&epub_path), None, full_data)
}

pub fn parse_epub_from_bytes(epub_bytes: Vec<u8>, full_data: bool) -> Result<EpubNovel, String> {
    let shared: std::sync::Arc<[u8]> = epub_bytes.into();

    let cursor = Cursor::new(std::sync::Arc::clone(&shared));
    let mut doc =
        EpubDoc::from_reader(cursor).map_err(|e| format!("Failed to parse EPUB: {}", e))?;

    parse_epub_with_doc(&mut doc, None, Some(shared), full_data)
}

/// Internal function to parse EPUB from EpubDoc
/// Handles both file path and bytes sources
fn parse_epub_with_doc<R: Read + Seek>(
    doc: &mut EpubDoc<R>,
    epub_path: Option<&str>,
    epub_bytes: Option<std::sync::Arc<[u8]>>,
    full_data: bool,
) -> Result<EpubNovel, String> {
    // Extract metadata
    let name = doc
        .mdata("title")
        .map(|m| m.value.clone())
        .unwrap_or_else(|| "Untitled".to_string());

    let author = doc.mdata("creator").map(|m| m.value.clone());
    let artist = doc.mdata("contributor").map(|m| m.value.clone());
    let summary = doc.mdata("description").map(|m| m.value.clone());
    // Extract cover
    let cover = doc.get_cover().map(|(data, _mime)| data);
    // Only extract chapters, cover, and resources if full_data is true
    let (chapters, images, stylesheets) = if full_data {
        // Extract chapters from spine with real names from TOC
        let spine = doc.spine.clone();
        let toc = doc.toc.clone();
        let chapters: Vec<EpubChapter> = spine
            .iter()
            .enumerate()
            .map(|(idx, item)| {
                let content = doc
                    .get_resource_str(&item.idref)
                    .map(|(c, _)| c)
                    .unwrap_or_default();

                // Try to find chapter name from TOC, by the file the
                // spine id stands for
                let resource_path = doc
                    .resources
                    .get(&item.idref)
                    .map(|r| r.path.to_string_lossy().to_string());
                let chapter_name =
                    find_chapter_name_from_toc(&toc, resource_path.as_deref(), &item.idref)
                        .unwrap_or_else(|| format!("Chapter {}", idx + 1));

                EpubChapter {
                    name: chapter_name,
                    content,
                    path: item.idref.clone(),
                }
            })
            .collect();

        // Extract resources with content only if we have a file path
        let (stylesheets, images) = if let Some(path) = epub_path {
            extract_resources_with_content(path).unwrap_or_else(|_| (vec![], vec![]))
        } else if let Some(bytes_arc) = epub_bytes {
            extract_resources_with_content_from_bytes(&bytes_arc)
                .unwrap_or_else(|_| (vec![], vec![]))
        } else {
            (vec![], vec![])
        };

        (chapters, images, stylesheets)
    } else {
        // Only metadata, no full data
        (vec![], vec![], vec![])
    };

    Ok(EpubNovel {
        name,
        cover,
        summary,
        author,
        artist,
        chapters,
        images,
        stylesheets,
    })
}

/// Extract CSS and image files with their binary content from EPUB (file path version)
fn extract_resources_with_content(
    epub_path: &str,
) -> Result<(Vec<EpubResource>, Vec<EpubResource>), String> {
    let file = fs::File::open(epub_path).map_err(|e| format!("Cannot open EPUB file: {}", e))?;
    let archive = ZipArchive::new(file).map_err(|e| format!("Invalid ZIP archive: {}", e))?;
    extract_resources_from_archive(archive)
}

/// Extract CSS and image files with their binary content from EPUB (bytes version)
fn extract_resources_with_content_from_bytes(
    epub_bytes: &[u8],
) -> Result<(Vec<EpubResource>, Vec<EpubResource>), String> {
    let cursor = Cursor::new(epub_bytes);
    let archive = ZipArchive::new(cursor).map_err(|e| format!("Invalid ZIP archive: {}", e))?;
    extract_resources_from_archive(archive)
}

/// Internal function to extract resources from a ZipArchive
fn extract_resources_from_archive<R: Read + Seek>(
    mut archive: ZipArchive<R>,
) -> Result<(Vec<EpubResource>, Vec<EpubResource>), String> {
    let mut stylesheets = Vec::new();
    let mut images = Vec::new();

    for i in 0..archive.len() {
        let mut file = archive
            .by_index(i)
            .map_err(|e| format!("Cannot read archive entry: {}", e))?;

        let name = file.name().to_string();
        // Older converters write `Images/P001.JPG`; the extension is
        // matched without case, as in rar.rs.
        let lower = name.to_ascii_lowercase();

        if lower.ends_with(".css") {
            let mut content = Vec::new();
            file.read_to_end(&mut content)
                .map_err(|e| format!("Cannot read CSS file: {}", e))?;

            stylesheets.push(EpubResource { name, content });
        } else if lower.ends_with(".jpg")
            || lower.ends_with(".jpeg")
            || lower.ends_with(".png")
            || lower.ends_with(".gif")
            || lower.ends_with(".svg")
            || lower.ends_with(".webp")
        {
            let mut content = Vec::new();
            file.read_to_end(&mut content)
                .map_err(|e| format!("Cannot read image file: {}", e))?;

            images.push(EpubResource { name, content });
        }
    }

    Ok((stylesheets, images))
}

/// Helper function to find chapter name from TOC for a spine item
/// The TOC points at files, so the item's manifest path is compared with each
/// entry's target (without its `#fragment`). A substring match of the id
/// named the wrong chapter: `c1` is part of `Text/c10.xhtml`.
fn find_chapter_name_from_toc(
    toc: &[epub::doc::NavPoint],
    resource_path: Option<&str>,
    resource_id: &str,
) -> Option<String> {
    if let Some(path) = resource_path {
        let path = normalize_toc_path(path);
        if let Some(found) = find_toc_label(toc, &|target| target == path) {
            return Some(found);
        }
    }
    // No entry for that path (or no manifest item, or a TOC that spells the
    // path differently): an entry for the file named exactly like the id.
    find_toc_label(toc, &|target| {
        Path::new(target).file_stem().and_then(|s| s.to_str()) == Some(resource_id)
    })
}

/// Depth-first search for the first TOC entry whose target matches.
fn find_toc_label(toc: &[epub::doc::NavPoint], matches: &dyn Fn(&str) -> bool) -> Option<String> {
    for nav_point in toc {
        let content = nav_point.content.to_string_lossy();
        let target = normalize_toc_path(content.split('#').next().unwrap_or_default());
        if matches(&target) {
            return Some(nav_point.label.clone());
        }

        // Recursively search in children
        if let Some(found_name) = find_toc_label(&nav_point.children, matches) {
            return Some(found_name);
        }
    }
    None
}

/// Manifest paths use `/`; TOC paths are joined with the platform separator.
fn normalize_toc_path(path: &str) -> String {
    path.replace('\\', "/")
}

/// Get chapter content from EPUB by path
pub fn get_chapter_content(epub_path: String, chapter_path: String) -> Result<String, String> {
    let mut doc = EpubDoc::new(&epub_path).map_err(|e| format!("Failed to open EPUB: {}", e))?;

    // Find and get the chapter content
    let (content, _mime) = doc
        .get_resource_str(&chapter_path)
        .ok_or_else(|| format!("Failed to read chapter: {}", chapter_path))?;

    Ok(content)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    /// A minimal EPUB 2: spine `c1`, `c10`, `ch003_xhtml`; the NCX lists
    /// `c10.xhtml` and `ch003.xhtml` but not `c1.xhtml`.
    fn sample_epub() -> Vec<u8> {
        let opf = r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Sample</dc:title>
    <dc:identifier id="id">sample</dc:identifier>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="c1" href="Text/c1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c10" href="Text/c10.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch003_xhtml" href="Text/ch003.xhtml" media-type="application/xhtml+xml"/>
    <item id="img" href="Images/P001.JPG" media-type="image/jpeg"/>
    <item id="css" href="Styles/Book.CSS" media-type="text/css"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="c1"/>
    <itemref idref="c10"/>
    <itemref idref="ch003_xhtml"/>
  </spine>
</package>"#;
        let ncx = r#"<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <docTitle><text>Sample</text></docTitle>
  <navMap>
    <navPoint id="n1" playOrder="1">
      <navLabel><text>The Tenth</text></navLabel>
      <content src="Text/c10.xhtml#start"/>
    </navPoint>
    <navPoint id="n2" playOrder="2">
      <navLabel><text>The Third</text></navLabel>
      <content src="Text/ch003.xhtml"/>
    </navPoint>
  </navMap>
</ncx>"#;
        let container = r#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#;
        let page = |t: &str| {
            format!("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>{t}</p></body></html>")
        };
        let files: Vec<(&str, Vec<u8>)> = vec![
            ("mimetype", b"application/epub+zip".to_vec()),
            ("META-INF/container.xml", container.as_bytes().to_vec()),
            ("OEBPS/content.opf", opf.as_bytes().to_vec()),
            ("OEBPS/toc.ncx", ncx.as_bytes().to_vec()),
            ("OEBPS/Text/c1.xhtml", page("one").into_bytes()),
            ("OEBPS/Text/c10.xhtml", page("ten").into_bytes()),
            ("OEBPS/Text/ch003.xhtml", page("three").into_bytes()),
            ("OEBPS/Images/P001.JPG", vec![0xFF, 0xD8, 0xFF, 0xD9]),
            ("OEBPS/Styles/Book.CSS", b"p { margin: 0 }".to_vec()),
        ];
        let mut writer = zip::ZipWriter::new(Cursor::new(Vec::new()));
        let options =
            SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        for (name, data) in files {
            writer.start_file(name, options).unwrap();
            writer.write_all(&data).unwrap();
        }
        writer.finish().unwrap().into_inner()
    }

    #[test]
    fn chapter_names_come_from_the_toc_entry_for_their_file() {
        let book = parse_epub_from_bytes(sample_epub(), true).unwrap();
        let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
        // `c1` is not in the TOC and must not take `c10.xhtml`'s title; the
        // Pandoc-style id `ch003_xhtml` resolves through its manifest path.
        assert_eq!(names, vec!["Chapter 1", "The Tenth", "The Third"]);
    }

    #[test]
    fn resources_with_upper_case_extensions_are_extracted() {
        let book = parse_epub_from_bytes(sample_epub(), true).unwrap();
        let images: Vec<&str> = book.images.iter().map(|r| r.name.as_str()).collect();
        let styles: Vec<&str> = book.stylesheets.iter().map(|r| r.name.as_str()).collect();
        assert_eq!(images, vec!["OEBPS/Images/P001.JPG"]);
        assert_eq!(styles, vec!["OEBPS/Styles/Book.CSS"]);
    }
}
