// C facade over TagLib (the tag engine, M1).
//
// Design: a stable C ABI over TagLib's unified PropertyMap + complex-property
// (picture) APIs, so the Swift layer never touches C++ types or manual lifetimes.
// All returned strings/arrays/byte buffers are malloc'd on this side and freed by
// the caller via tk_free_*. Keys use TagLib's standardized uppercase property names
// (TITLE, ARTIST, ALBUM, ...) — the facade upper-cases keys so callers needn't.
//
// Round-trip safety (FMT-03): writes go through read-modify-write of the full
// PropertyMap, so untouched text frames are rewritten unchanged and pictures
// (handled separately via complexProperties) are never disturbed by a text edit.

#include "TagKitC.h"

#include <taglib/aifffile.h>
#include <taglib/asftag.h>
#include <taglib/audioproperties.h>
#include <taglib/dsffile.h>
#include <taglib/fileref.h>
#include <taglib/id3v1tag.h>
#include <taglib/id3v2header.h>
#include <taglib/id3v2tag.h>
#include <taglib/infotag.h>
#include <taglib/matroskafile.h>
#include <taglib/mp4item.h>
#include <taglib/mp4itemfactory.h>
#include <taglib/mpegfile.h>
#include <taglib/tbytevector.h>
#include <taglib/tfile.h>
#include <taglib/tlist.h>
#include <taglib/tmap.h>
#include <taglib/tpropertymap.h>
#include <taglib/textidentificationframe.h>
#include <taglib/tstringlist.h>
#include <taglib/tvariant.h>
#include <taglib/wavfile.h>

#include <cstdlib>
#include <cstring>
#include <mutex>
#include <set>
#include <string>

struct TKFile {
    TagLib::FileRef ref;
    /// Keys set or cleared through tk_set_property since the file was opened. An AIFF text
    /// chunk never fills one of these back in (#18), so clearing a field sticks.
    std::set<std::string> touched;
    explicit TKFile(const TagLib::FileRef &r) : ref(r) {}
};

namespace {

// Heap-copies a TagLib::String as a NUL-terminated UTF-8 C string (malloc'd).
char *dupUTF8(const TagLib::String &s) {
    const std::string u = s.to8Bit(true);
    char *p = static_cast<char *>(std::malloc(u.size() + 1));
    if (!p) return nullptr;
    std::memcpy(p, u.c_str(), u.size() + 1);
    return p;
}

TagLib::String upperKey(const char *key) {
    return TagLib::String(key, TagLib::String::UTF8).upper();
}

// Allocates a char* array and fills it from a StringList. Returns nullptr (and
// sets *out_count = 0) for an empty list.
char **dupStringList(const TagLib::StringList &list, size_t *out_count) {
    const size_t n = list.size();
    if (out_count) *out_count = 0;
    if (n == 0) return nullptr;
    char **arr = static_cast<char **>(std::malloc(sizeof(char *) * n));
    if (!arr) return nullptr;
    size_t i = 0;
    for (const auto &s : list) arr[i++] = dupUTF8(s);
    if (out_count) *out_count = n;
    return arr;
}

// TagLib builds several shared lookup maps lazily, on first use, with no lock
// (e.g. MP4::ItemFactory's singleton fills its name<->key maps inside
// nameForPropertyKey). Two threads touching MP4 tags for the first time race on
// those maps and crash. Touch every such map once, under call_once, before any
// file is opened. Audited lazily-filled shared state in TagLib 2.x:
//   - MP4::ItemFactory (singleton): propertyKeyForName, nameForPropertyKey,
//     handlerTypeForName
//   - RIFF::Info::Tag::setProperties: function-local static idForPropertyKey
//   - ASF::Tag::setProperties: function-local static reverseKeyMap
//   - ID3v2::TextIdentificationFrame::involvedPeopleMap: function-local static
// ID3v2::FrameFactory, Xiph and APE keep no lazily built shared maps.
// Matroska (TagLib 2.2+) maps keys through a constexpr table, but EBML::randomUID keeps a
// static, unlocked random generator, called when a cover is attached or a chapter without
// an id is written. matroskaMutex below serializes those calls.
// Caveat: the ASF warm-up below does not make ASF safe. ASF::Tag::setProperties still
// writes its static map on every call, so ASF/WMA is not thread-safe if it is ever
// added to SupportedFormats.
std::once_flag warmUpFlag;

void warmUpTagLib() {
    // MP4: fills all three ItemFactory maps (itemFromProperty reaches
    // handlerTypeForName).
    const TagLib::MP4::ItemFactory *mp4 = TagLib::MP4::ItemFactory::instance();
    (void)mp4->nameForPropertyKey("TITLE");
    (void)mp4->propertyKeyForName("\251nam");
    (void)mp4->itemFromProperty("TRACKNUMBER", TagLib::StringList("1/2"));
    // RIFF INFO and ASF: setProperties fills their function-local static maps.
    {
        TagLib::RIFF::Info::Tag info;
        info.setProperties(TagLib::PropertyMap());
    }
    {
        TagLib::ASF::Tag asf;
        asf.setProperties(TagLib::PropertyMap());
    }
    (void)TagLib::ID3v2::TextIdentificationFrame::involvedPeopleMap();
}

// Held around the Matroska calls that can reach EBML::randomUID (see the audit above).
std::mutex matroskaMutex;

bool isMatroska(TKFile *f) {
    return dynamic_cast<TagLib::Matroska::File *>(f->ref.file()) != nullptr;
}

// The file's fields. ffmpeg and others store a Matroska file's title only as the segment
// title, which TagLib's tag title() falls back to but its property map leaves out; add it as
// TITLE so the file doesn't read as untitled. Saving a new title writes a TITLE tag, which
// players read before the segment title. Clearing TITLE leaves the segment title, so it
// shows again on the next read.
// AIFF's own text chunks (#18). ffmpeg and some other tools write a title, author, comment
// and copyright as NAME/AUTH/ANNO/"(c) " chunks instead of an ID3 chunk, and TagLib reads
// only ID3 in AIFF. RIFF::File keeps its chunk list protected; this class only names those
// members so they can be called on a file TagLib opened, and is never constructed.
struct AIFFChunks : TagLib::RIFF::AIFF::File {
    struct Mapping {
        const char *chunk;
        const char *key;
    };
    static constexpr Mapping mappings[] = {
        {"NAME", "TITLE"}, {"AUTH", "ARTIST"}, {"ANNO", "COMMENT"}, {"(c) ", "COPYRIGHT"}};

    // True for well-formed UTF-8 (checked here, because TagLib logs an error to the console
    // for every invalid byte sequence it is asked to decode).
    static bool isUTF8(const TagLib::ByteVector &data) {
        const auto *p = reinterpret_cast<const unsigned char *>(data.data());
        const size_t n = data.size();
        for (size_t i = 0; i < n;) {
            const unsigned char c = p[i];
            size_t extra = c < 0x80 ? 0 : (c >> 5) == 0x6 ? 1 : (c >> 4) == 0xE ? 2
                         : (c >> 3) == 0x1E ? 3 : 4;
            if (extra == 4 || (extra == 1 && c < 0xC2) || (extra > 0 && i + extra >= n))
                return false;
            for (size_t k = 1; k <= extra; k++) {
                if ((p[i + k] & 0xC0) != 0x80) return false;
            }
            i += extra + 1;
        }
        return true;
    }

    // Chunk text: UTF-8 when it is valid UTF-8, else Latin-1 (the format says ASCII);
    // trailing NULs and spaces dropped.
    static TagLib::String text(const TagLib::ByteVector &data) {
        int end = static_cast<int>(data.size());
        while (end > 0 && (data[end - 1] == '\0' || data[end - 1] == ' ')) end--;
        const TagLib::ByteVector trimmed = data.mid(0, static_cast<unsigned int>(end));
        const TagLib::String::Type type = isUTF8(trimmed) ? TagLib::String::UTF8
                                                          : TagLib::String::Latin1;
        return TagLib::String(trimmed, type).stripWhiteSpace();
    }

    // The fields the text chunks hold, in chunk order (several ANNO chunks give several
    // comments). Empty for a file that isn't AIFF.
    static TagLib::PropertyMap read(TagLib::File *file) {
        TagLib::PropertyMap found;
        auto *aiff = dynamic_cast<TagLib::RIFF::AIFF::File *>(file);
        if (!aiff) return found;
        auto count = &AIFFChunks::chunkCount;
        auto name = &AIFFChunks::chunkName;
        auto data = &AIFFChunks::chunkData;
        for (unsigned int i = 0; i < (aiff->*count)(); i++) {
            const TagLib::ByteVector id = (aiff->*name)(i);
            for (const auto &m : mappings) {
                if (id != TagLib::ByteVector(m.chunk, 4)) continue;
                const TagLib::String value = text((aiff->*data)(i));
                if (value.isEmpty()) continue;
                TagLib::StringList list = found[m.key];
                list.append(value);
                found.replace(m.key, list);
            }
        }
        return found;
    }

    // Removes every text chunk. TagLib writes the change to the file at once.
    static void remove(TagLib::RIFF::AIFF::File *aiff) {
        void (TagLib::RIFF::File::*removeNamed)(const TagLib::ByteVector &) =
            &AIFFChunks::removeChunk;
        for (const auto &m : mappings) (aiff->*removeNamed)(TagLib::ByteVector(m.chunk, 4));
    }
};

// Adds the AIFF text-chunk fields that `props` lacks and that weren't set or cleared since
// the file was opened: the tag's own values win over the chunks.
void addAIFFChunkFields(TKFile *f, TagLib::PropertyMap &props) {
    for (const auto &field : AIFFChunks::read(f->ref.file())) {
        if (props.contains(field.first)) continue;
        if (f->touched.count(field.first.to8Bit(true))) continue;
        props.insert(field.first, field.second);
    }
}

TagLib::PropertyMap readProperties(TKFile *f) {
    TagLib::PropertyMap props = f->ref.properties();
    if (!props.contains("TITLE") && isMatroska(f)) {
        const TagLib::String title = f->ref.tag() ? f->ref.tag()->title() : TagLib::String();
        if (!title.isEmpty()) props.insert("TITLE", TagLib::StringList(title));
    }
    addAIFFChunkFields(f, props);
    return props;
}

} // namespace

TKFile *tk_open(const char *path) {
    if (!path) return nullptr;
    std::call_once(warmUpFlag, warmUpTagLib);
    TagLib::FileRef ref(path);
    if (ref.isNull() || ref.file() == nullptr) return nullptr;
    return new TKFile(ref);
}

void tk_close(TKFile *f) {
    delete f;
}

long long tk_duration_ms(TKFile *f) {
    if (!f) return -1;
    const TagLib::AudioProperties *props = f->ref.audioProperties();
    if (!props) return -1;
    return props->lengthInMilliseconds();
}

char **tk_property(TKFile *f, const char *key, size_t *out_count) {
    if (out_count) *out_count = 0;
    if (!f || !key) return nullptr;
    const TagLib::PropertyMap props = readProperties(f);
    const TagLib::String k = upperKey(key);
    if (!props.contains(k)) return nullptr;
    return dupStringList(props[k], out_count);
}

bool tk_set_property(TKFile *f, const char *key, const char *const *values, size_t count) {
    if (!f || !key) return false;
    const TagLib::String k = upperKey(key);
    f->touched.insert(k.to8Bit(true));
    TagLib::PropertyMap props = f->ref.properties();
    if (count == 0 || values == nullptr) {
        props.erase(k);
    } else {
        TagLib::StringList list;
        for (size_t i = 0; i < count; i++) {
            if (values[i]) list.append(TagLib::String(values[i], TagLib::String::UTF8));
        }
        props.replace(k, list);
    }
    // TagLib hands back what the format can't store (for example "=" or non-ASCII
    // characters in a Vorbis or MP4 key); report that key instead of dropping it (#33).
    const TagLib::PropertyMap rejected = f->ref.setProperties(props);
    return !(count > 0 && rejected.contains(k));
}

char **tk_all_keys(TKFile *f, size_t *out_count) {
    if (out_count) *out_count = 0;
    if (!f) return nullptr;
    TagLib::StringList keys;
    for (const auto &p : readProperties(f)) keys.append(p.first);
    return dupStringList(keys, out_count);
}

unsigned char *tk_cover(TKFile *f, size_t *out_len, char **out_mime) {
    if (out_len) *out_len = 0;
    if (out_mime) *out_mime = nullptr;
    if (!f) return nullptr;
    const TagLib::List<TagLib::VariantMap> pics = f->ref.complexProperties("PICTURE");
    if (pics.isEmpty()) return nullptr;
    TagLib::VariantMap pic = pics.front();
    const TagLib::ByteVector data = pic["data"].value<TagLib::ByteVector>();
    if (data.isEmpty()) return nullptr;
    const size_t len = data.size();
    unsigned char *buf = static_cast<unsigned char *>(std::malloc(len));
    if (!buf) return nullptr;
    std::memcpy(buf, data.data(), len);
    if (out_len) *out_len = len;
    if (out_mime) *out_mime = dupUTF8(pic["mimeType"].value<TagLib::String>());
    return buf;
}

bool tk_set_cover(TKFile *f, const unsigned char *data, size_t len, const char *mime) {
    if (!f || !data || len == 0) return false;
    TagLib::VariantMap pic;
    pic.insert("data", TagLib::ByteVector(reinterpret_cast<const char *>(data),
                                          static_cast<unsigned int>(len)));
    pic.insert("mimeType", TagLib::String(mime ? mime : "image/jpeg", TagLib::String::UTF8));
    pic.insert("pictureType", TagLib::String("Front Cover"));
    TagLib::List<TagLib::VariantMap> pics;
    pics.append(pic);
    std::unique_lock<std::mutex> lock(matroskaMutex, std::defer_lock);
    if (isMatroska(f)) lock.lock();
    return f->ref.setComplexProperties("PICTURE", pics);
}

bool tk_remove_cover(TKFile *f) {
    if (!f) return false;
    return f->ref.setComplexProperties("PICTURE", TagLib::List<TagLib::VariantMap>());
}

namespace {

// The ID3v2 version to write (TAG-02/06, #95, #103): 3 or 4 when the user chose one,
// otherwise the one the file has on disk, so an ID3v2.3 tag isn't rewritten as 2.4 (which
// some players read badly). TagLib's default, 2.4, for a file without one.
TagLib::ID3v2::Version id3v2Version(int chosen, bool onDisk, TagLib::ID3v2::Tag *tag) {
    if (chosen == 3) return TagLib::ID3v2::v3;
    if (chosen == 4) return TagLib::ID3v2::v4;
    if (onDisk && tag && tag->header()->majorVersion() == 3) return TagLib::ID3v2::v3;
    return TagLib::ID3v2::v4;
}

// ID3v2.3 has no list of values in one frame: a reader stops at the first null, so a
// second artist written null-separated is hidden from strict v2.3 players (#16). For a v2.3
// save, join every text frame's values with "/", the v2.3 convention. Reading never splits
// on "/" (it would break "AC/DC"), so the joined text reads back as one value. Involved-
// people frames (TIPL/TMCL/IPLS) hold role/name pairs and are left to TagLib.
void joinValuesForV23(TagLib::ID3v2::Tag *tag) {
    if (!tag) return;
    for (TagLib::ID3v2::Frame *frame : tag->frameList()) {
        const TagLib::ByteVector id = frame->frameID();
        if (id == "TIPL" || id == "TMCL" || id == "IPLS") continue;
        if (auto *user = dynamic_cast<TagLib::ID3v2::UserTextIdentificationFrame *>(frame)) {
            // TXXX: the first field is the description, the rest are values.
            TagLib::StringList values = user->fieldList();
            if (values.size() <= 2) continue;
            values.erase(values.begin());
            user->setText(TagLib::StringList(values.toString("/")));
        } else if (auto *text = dynamic_cast<TagLib::ID3v2::TextIdentificationFrame *>(frame)) {
            const TagLib::StringList values = text->fieldList();
            if (values.size() <= 1) continue;
            text->setText(TagLib::StringList(values.toString("/")));
        }
    }
}

// The version to save, after joining values when it is v2.3.
TagLib::ID3v2::Version prepareID3v2(int chosen, bool onDisk, TagLib::ID3v2::Tag *tag) {
    const TagLib::ID3v2::Version version = id3v2Version(chosen, onDisk, tag);
    if (version == TagLib::ID3v2::v3) joinValuesForV23(tag);
    return version;
}

} // namespace

bool tk_save(TKFile *f, int id3v2_version, bool remove_id3v1) {
    if (!f) return false;
    TagLib::File *file = f->ref.file();
    // Each call is TagLib's own save() with only the ID3v2 version and ID3v1 handling changed.
    if (auto *mp3 = dynamic_cast<TagLib::MPEG::File *>(file)) {
        int tags = TagLib::MPEG::File::AllTags;
        // TagLib's save() adds an ID3v1 tag to every MP3 with ID3v2. Write ID3v1 only when
        // the file already has one and the user keeps it (#99, #103).
        if (remove_id3v1 || !mp3->hasID3v1Tag()) {
            // Values only the ID3v1 tag holds move to ID3v2 before it goes.
            if (mp3->ID3v1Tag()) TagLib::Tag::duplicate(mp3->ID3v1Tag(), mp3->ID3v2Tag(true), false);
            tags &= ~TagLib::MPEG::File::ID3v1;
        }
        return mp3->save(tags, TagLib::File::StripOthers,
                         prepareID3v2(id3v2_version, mp3->hasID3v2Tag(), mp3->ID3v2Tag()));
    }
    if (auto *wav = dynamic_cast<TagLib::RIFF::WAV::File *>(file)) {
        return wav->save(TagLib::RIFF::WAV::File::AllTags, TagLib::File::StripOthers,
                         prepareID3v2(id3v2_version, wav->hasID3v2Tag(), wav->ID3v2Tag()));
    }
    if (auto *aiff = dynamic_cast<TagLib::RIFF::AIFF::File *>(file)) {
        // AIFF text chunks (#18): their values move into the ID3 tag (unless the tag has the
        // field, or it was set or cleared in this session), then the chunks go, so the file
        // keeps one copy. Same as ID3v1 above.
        TagLib::PropertyMap props = aiff->properties();
        const unsigned int before = props.size();
        addAIFFChunkFields(f, props);
        if (props.size() != before) aiff->setProperties(props);
        AIFFChunks::remove(aiff);
        return aiff->save(prepareID3v2(id3v2_version, aiff->hasID3v2Tag(), aiff->tag()));
    }
    // DSF keeps its ID3v2 tag at the end of the file. tag() is the one read from disk, or a
    // new empty v2.4 tag when there was none.
    if (auto *dsf = dynamic_cast<TagLib::DSF::File *>(file)) {
        return dsf->save(prepareID3v2(id3v2_version, true, dsf->tag()));
    }
    std::unique_lock<std::mutex> lock(matroskaMutex, std::defer_lock);
    if (isMatroska(f)) lock.lock();
    return f->ref.save();
}

void tk_free_string(char *s) {
    std::free(s);
}

void tk_free_strings(char **a, size_t count) {
    if (!a) return;
    for (size_t i = 0; i < count; i++) std::free(a[i]);
    std::free(a);
}

void tk_free_bytes(unsigned char *b) {
    std::free(b);
}
