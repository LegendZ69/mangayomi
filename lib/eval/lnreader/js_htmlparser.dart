import 'package:flutter_qjs/flutter_qjs.dart';

class JsHtmlParser {
  late JavascriptRuntime runtime;
  JsHtmlParser(this.runtime);

  void init() {
    runtime.evaluate('''
class Parser {
    // As in htmlparser2, the handlers come first and the parser's own options
    // second; entities are decoded unless decodeEntities is false.
    constructor(options = {}, parserOptions = {}) {
        this.options = options;
        this.buffer = '';
        this.decodeEntities = parserOptions?.decodeEntities !== false;
    }

    decode(text) {
        if (!this.decodeEntities || text.indexOf('&') === -1) return text;
        return text.replace(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]*);/g, (match, entity) => {
            if (entity[0] === '#') {
                const hex = entity[1] === 'x' || entity[1] === 'X';
                const code = parseInt(entity.slice(hex ? 2 : 1), hex ? 16 : 10);
                return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : match;
            }
            const named = Parser.entities[entity];
            return named === undefined ? match : named;
        });
    }

    isVoidElement(name) {
      return [
        "area",
        "base",
        "basefont",
        "br",
        "col",
        "command",
        "embed",
        "frame",
        "hr",
        "img",
        "input",
        "isindex",
        "keygen",
        "link",
        "meta",
        "param",
        "source",
        "track",
        "wbr",
      ].includes(name);
    }

    write(html) {
        this.buffer += html;
        let i = 0;
        let textStart = 0;
        const len = this.buffer.length;

        while (i < len) {
            const ch = this.buffer[i];

            // Quotes in text are only text. Taking them for string literals,
            // as this did, hid every tag up to the next apostrophe ("Don't").
            // Attribute quotes are read with the attributes, and script and
            // style bodies are skipped whole below.
            if (ch === '<') {
                // Emit any text before the tag
                if (i > textStart && this.options.ontext) {
                    const text = this.buffer.slice(textStart, i);
                    this.options.ontext(this.decode(text));
                }

                const tagStart = i;
                i++;

                const isClosing = this.buffer[i] === '/';
                if (isClosing) i++;

                // Parse tag name
                const nameStart = i;
                while (i < len && /[a-zA-Z0-9:-]/.test(this.buffer[i])) i++;
                const nameEnd = i;
                const tagName = this.buffer.slice(nameStart, nameEnd);

                if (isClosing) {
                    // A void element was closed when it opened.
                    if (this.options.onclosetag && !this.isVoidElement(tagName.toLowerCase())) {
                        this.options.onclosetag(tagName);
                    }
                } else {
                    if (this.options.onopentagname) {
                        this.options.onopentagname(tagName);
                    }
                }

                // Parse attributes
                let attrs = {};
                let attrName = '';
                let attrValue = '';
                let readingAttrName = true;
                let inAttrQuote = null;
                let selfClosing = false;

                while (i < len && this.buffer[i] !== '>') {
                    const c = this.buffer[i];

                    // Skip over whitespace
                    if (/\\s/.test(c)) {
                        i++;
                        continue;
                    }

                    // Handle self-closing tag
                    if (c === '/' && this.buffer[i + 1] === '>') {
                        if (!isClosing && this.options.onselfclosingtag) {
                            this.options.onselfclosingtag();
                        }
                        // The tag ends here. Going on in this loop read the
                        // text and the next tag as attributes of this one, and
                        // reported it open twice.
                        selfClosing = true;
                        i++;
                        break;
                    }

                    // Parse attribute name
                    let attrStart = i;
                    while (i < len && /[^\\s=>]/.test(this.buffer[i])) i++;
                    attrName = this.buffer.slice(attrStart, i);

                    // Skip whitespace after name
                    while (i < len && /\\s/.test(this.buffer[i])) i++;

                    // Expect '='
                    if (this.buffer[i] === '=') {
                        i++; // skip '='

                        // Skip whitespace after '='
                        while (i < len && /\\s/.test(this.buffer[i])) i++;

                        const quote = this.buffer[i];
                        if (quote === '"' || quote === "'") {
                            inAttrQuote = quote;
                            i++; // skip quote

                            const valStart = i;
                            while (i < len && this.buffer[i] !== inAttrQuote) i++;
                            attrValue = this.decode(this.buffer.slice(valStart, i));
                            i++; // skip closing quote
                        } else {
                            // Unquoted value
                            const valStart = i;
                            while (i < len && /[^\\s>]/.test(this.buffer[i])) i++;
                            attrValue = this.decode(this.buffer.slice(valStart, i));
                        }

                        // Emit merged attribute callback
                        if (this.options.onattribute) {
                            this.options.onattribute(attrName, attrValue);
                        }

                        attrs[attrName] = attrValue;
                        attrName = '';
                        attrValue = '';
                    } else {
                        // attribute without value (e.g. `disabled`)
                        if (this.options.onattribute) {
                            this.options.onattribute(attrName, "");
                        }
                        attrs[attrName] = "";
                        attrName = '';
                    }
                }

                // Closing normal tag '>'
                i++; // skip '>'

                if (!isClosing && this.options.onopentag) {
                    this.options.onopentag(tagName, attrs);
                }

                if (this.options.onopentagend) {
                    this.options.onopentagend();
                }

                // Void elements have no closing tag, so htmlparser2 closes
                // them at once.
                if (!isClosing && this.options.onclosetag && this.isVoidElement(tagName.toLowerCase())) {
                    this.options.onclosetag(tagName);
                }

                textStart = i;

                // A script or style body is raw text up to its closing tag:
                // a "<" in it opens no tag.
                if (!isClosing && !selfClosing && /^(script|style)\$/i.test(tagName)) {
                    const end = this.buffer.toLowerCase().indexOf('</' + tagName.toLowerCase(), i);
                    const stop = end === -1 ? len : end;
                    if (stop > i && this.options.ontext) {
                        this.options.ontext(this.buffer.slice(i, stop));
                    }
                    i = stop;
                    textStart = stop;
                }
            } else {
                i++;
            }
        }

        // Emit any remaining text
        if (textStart < len && this.options.ontext) {
            const text = this.buffer.slice(textStart, len);
            this.options.ontext(this.decode(text));
        }
    }

    end() {
        if (this.options.onend) {
            this.options.onend();
        }
    }
}

// The named entities sites use in titles and text; numeric ones are decoded
// whatever their number.
Parser.entities = {
    amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: "\u00a0",
    ndash: "\u2013", mdash: "\u2014", lsquo: "\u2018", rsquo: "\u2019",
    sbquo: "\u201a", ldquo: "\u201c", rdquo: "\u201d", bdquo: "\u201e",
    hellip: "\u2026", bull: "\u2022", middot: "\u00b7", laquo: "\u00ab",
    raquo: "\u00bb", copy: "\u00a9", reg: "\u00ae", trade: "\u2122",
    deg: "\u00b0", times: "\u00d7", shy: "\u00ad", euro: "\u20ac",
};
''');
  }
}
