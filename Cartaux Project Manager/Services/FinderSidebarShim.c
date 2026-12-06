//
//  FinderSidebarShim.c
//  Trägt Projektordner in die Favoriten der Finder-Seitenleiste ein und
//  wieder aus.
//
//  WARUM C UND NICHT SWIFT:
//  Die API (`LSSharedFileList`) stammt aus einer Zeit vor ARC. Sie arbeitet
//  mit Sonderwerten wie `kLSSharedFileListItemLast`, die KEINE echten
//  Objekte sind – in Swift versucht die Speicherverwaltung sie trotzdem zu
//  verwalten, und das Programm stürzt ab (nachgemessen: Absturz direkt im
//  Einfüge-Aufruf). In C ist das kein Thema: Dort sind es einfach Zeiger.
//
//  WARUM SCHWACH GEBUNDEN (`weak_import`):
//  Apple hat die API 2015 für „nicht mehr unterstützt“ erklärt. Sie
//  funktioniert auf macOS 26 nachweislich noch (gemessen), aber wenn sie in
//  einer künftigen Fassung verschwindet, darf das NICHT dazu führen, dass
//  die App gar nicht mehr startet. Über `weak_import` wird das Symbol beim
//  Start nicht gebraucht: Fehlt es, ist der Zeiger NULL und
//  `CartauxFinderSidebarIsAvailable()` meldet „nicht verfügbar“. Alles
//  andere im Programm läuft unberührt weiter.
//
//  WARUM MIT KANONISCHEN PFADEN VERGLICHEN WIRD:
//  Der Finder liefert aufgelöste Pfade (Symlinks aufgelöst, Ordner mit
//  abschließendem Schrägstrich) – der von der App gebaute Pfad ist das
//  nicht. Ein Vergleich der rohen Zeichenketten schlägt deshalb fehl, und
//  dann würde ein bereits vorhandener Eintrag bei JEDEM Durchlauf erneut
//  eingefügt. Nachgemessen mit `/tmp/...`, das der Finder als
//  `/private/tmp/...` zurückgibt: die Seitenleiste bekam Doppel-Einträge.
//  Deshalb wird über `realpath` auf beiden Seiten dieselbe Form hergestellt.
//

#include <CoreServices/CoreServices.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

extern LSSharedFileListRef LSSharedFileListCreate(CFAllocatorRef, CFStringRef, CFTypeRef)
    __attribute__((weak_import));
extern CFArrayRef LSSharedFileListCopySnapshot(LSSharedFileListRef, UInt32 *)
    __attribute__((weak_import));
extern LSSharedFileListItemRef LSSharedFileListInsertItemURL(
    LSSharedFileListRef, LSSharedFileListItemRef, CFStringRef, IconRef, CFURLRef,
    CFDictionaryRef, CFArrayRef) __attribute__((weak_import));
extern OSStatus LSSharedFileListItemRemove(LSSharedFileListRef, LSSharedFileListItemRef)
    __attribute__((weak_import));
extern CFURLRef LSSharedFileListItemCopyResolvedURL(LSSharedFileListItemRef, LSSharedFileListResolutionFlags, CFErrorRef *)
    __attribute__((weak_import));
extern CFTypeRef LSSharedFileListItemCopyProperty(LSSharedFileListItemRef, CFStringRef)
    __attribute__((weak_import));

/// Schlüssel, mit dem EIGENE Einträge erkannt werden.
///
/// Ohne diese Markierung müsste die App beim Aufräumen raten, welche
/// Favoriten von ihr stammen und welche der Nutzer selbst angelegt hat – und
/// würde im Zweifel seine Einträge löschen.
static const char *kMarkerKey = "cartauxProjectFolder";

/// Ist die API überhaupt benutzbar? Siehe Kopf-Kommentar.
bool CartauxFinderSidebarIsAvailable(void) {
    // Erst laden, dann prüfen: Das Framework ist beim Start der App nicht
    // zwangsläufig geladen, und ein schwaches Symbol wird erst beim Binden
    // gefunden, wenn das Bild da ist. `dlopen` ist billig, wenn es schon
    // geladen ist.
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
    return LSSharedFileListCreate != NULL
        && LSSharedFileListCopySnapshot != NULL
        && LSSharedFileListInsertItemURL != NULL
        && LSSharedFileListItemRemove != NULL
        && LSSharedFileListItemCopyResolvedURL != NULL
        && LSSharedFileListItemCopyProperty != NULL;
}

/// Die kanonische Form eines Pfads: Symbole aufgelöst, ohne abschließenden
/// Schrägstrich. `outBuffer` muss `PATH_MAX` fassen. Gibt `outBuffer` zurück
/// oder den Eingabepfad, wenn er sich nicht auflösen lässt (z. B. weil der
/// Ordner gar nicht existiert – dann bleibt der Pfad, wie er ist).
static const char *CartauxCanonicalPath(const char *path, char *outBuffer) {
    if (path == NULL) return NULL;
    if (realpath(path, outBuffer) != NULL) return outBuffer;
    return path;
}

/// Bringt die Favoriten in Übereinstimmung mit der übergebenen Liste von
/// Ordnerpfaden: fehlende werden eingefügt (mit Markierung), eigene nicht
/// mehr benötigte entfernt. Selbst angelegte Favoriten des Nutzers bleiben
/// unangetastet.
///
/// Rückgabe: Anzahl der Änderungen, oder ein negativer Fehlercode.
///    0 = nichts zu tun (alles schon richtig)
///   -1 = API nicht verfügbar
///   -2 = Favoritenliste nicht lesbar
int32_t CartauxFinderSidebarSync(const char *const *paths, int32_t pathCount) {
    if (!CartauxFinderSidebarIsAvailable()) return -1;

    LSSharedFileListRef list = LSSharedFileListCreate(NULL, kLSSharedFileListFavoriteItems, NULL);
    if (list == NULL) return -2;

    // --- Wunschpfade aufbereiten ----------------------------------------
    int32_t requestedCount = (paths != NULL && pathCount > 0) ? pathCount : 0;
    CFStringRef *wantedPaths = calloc((size_t)requestedCount + 1, sizeof(CFStringRef));
    char **wantedCanonical = calloc((size_t)requestedCount + 1, sizeof(char *));
    bool *wantedSeen = calloc((size_t)requestedCount + 1, sizeof(bool));
    int32_t usableCount = 0;

    for (int32_t i = 0; i < requestedCount; i++) {
        if (paths[i] == NULL) continue;
        char canonicalBuffer[PATH_MAX];
        const char *canonical = CartauxCanonicalPath(paths[i], canonicalBuffer);
        if (canonical == NULL) continue;
        CFStringRef pathString = CFStringCreateWithCString(NULL, canonical, kCFStringEncodingUTF8);
        if (pathString == NULL) continue;
        wantedPaths[usableCount] = pathString;
        wantedCanonical[usableCount] = strdup(canonical);
        usableCount++;
    }

    CFStringRef markerKey = CFStringCreateWithCString(NULL, kMarkerKey, kCFStringEncodingUTF8);

    CFArrayRef snapshot = LSSharedFileListCopySnapshot(list, NULL);
    if (snapshot == NULL) {
        for (int32_t i = 0; i < usableCount; i++) {
            CFRelease(wantedPaths[i]);
            free(wantedCanonical[i]);
        }
        free(wantedPaths);
        free(wantedCanonical);
        free(wantedSeen);
        CFRelease(markerKey);
        CFRelease(list);
        return -2;
    }

    // --- Vorhandene Einträge durchsehen ---------------------------------
    CFIndex snapshotCount = CFArrayGetCount(snapshot);
    CFMutableArrayRef staleOwnedItems = CFArrayCreateMutable(NULL, snapshotCount, &kCFTypeArrayCallBacks);

    for (CFIndex i = 0; i < snapshotCount; i++) {
        LSSharedFileListItemRef item = (LSSharedFileListItemRef)CFArrayGetValueAtIndex(snapshot, i);
        if (item == NULL) continue;

        CFURLRef resolved = LSSharedFileListItemCopyResolvedURL(item, 0, NULL);
        if (resolved == NULL) continue;
        CFStringRef resolvedPath = CFURLCopyFileSystemPath(resolved, kCFURLPOSIXPathStyle);
        CFRelease(resolved);
        if (resolvedPath == NULL) continue;

        char rawBuffer[PATH_MAX];
        if (!CFStringGetFileSystemRepresentation(resolvedPath, rawBuffer, sizeof(rawBuffer))) {
            CFRelease(resolvedPath);
            continue;
        }
        CFRelease(resolvedPath);

        char canonicalBuffer[PATH_MAX];
        const char *canonical = CartauxCanonicalPath(rawBuffer, canonicalBuffer);

        int32_t matchIndex = -1;
        for (int32_t w = 0; w < usableCount; w++) {
            if (strcmp(wantedCanonical[w], canonical) == 0) {
                matchIndex = w;
                break;
            }
        }

        CFTypeRef marker = LSSharedFileListItemCopyProperty(item, markerKey);
        bool isOurs = (marker != NULL);

        if (matchIndex >= 0) {
            // Schon da – nicht noch einmal einfügen. Egal, ob unser eigener
            // Eintrag oder ein selbst angelegter Favorit des Nutzers.
            wantedSeen[matchIndex] = true;
        } else if (isOurs) {
            // Von uns, wird aber nicht mehr gebraucht → weg damit.
            CFArrayAppendValue(staleOwnedItems, item);
        }
        // Weder gewünscht noch von uns: ein eigener Favorit des Nutzers.

        if (marker != NULL) CFRelease(marker);
    }

    int32_t changes = 0;

    // --- Entfernen ------------------------------------------------------
    for (CFIndex i = 0; i < CFArrayGetCount(staleOwnedItems); i++) {
        LSSharedFileListItemRef item = (LSSharedFileListItemRef)CFArrayGetValueAtIndex(staleOwnedItems, i);
        if (LSSharedFileListItemRemove(list, item) == noErr) changes++;
    }

    // --- Einfügen -------------------------------------------------------
    CFMutableDictionaryRef properties = CFDictionaryCreateMutable(
        NULL, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionaryAddValue(properties, markerKey, kCFBooleanTrue);

    for (int32_t i = 0; i < usableCount; i++) {
        if (wantedSeen[i]) continue;

        CFURLRef url = CFURLCreateWithFileSystemPath(NULL, wantedPaths[i], kCFURLPOSIXPathStyle, true);
        if (url == NULL) continue;

        // `kLSSharedFileListItemLast` hängt am Ende an – genau dort, wo in
        // der Finder-Seitenleiste auch ein selbst hineingezogener Ordner
        // landet.
        LSSharedFileListItemRef inserted = LSSharedFileListInsertItemURL(
            list, kLSSharedFileListItemLast, NULL, NULL, url, properties, NULL);
        if (inserted != NULL) {
            changes++;
            CFRelease(inserted);
        }
        CFRelease(url);
    }

    CFRelease(properties);
    CFRelease(staleOwnedItems);
    CFRelease(snapshot);
    CFRelease(markerKey);

    for (int32_t i = 0; i < usableCount; i++) {
        CFRelease(wantedPaths[i]);
        free(wantedCanonical[i]);
    }
    free(wantedPaths);
    free(wantedCanonical);
    free(wantedSeen);
    CFRelease(list);
    return changes;
}
