import Foundation

/// Der lokale Vorrat: fertige Versüßer für Tage ohne Token, ohne Netz
/// oder nach ausgeschöpftem Budget.
///
/// **Warum das Feature auch ohne KI funktioniert:** Ein Alltagsversüßer,
/// der nur mit Internet und Guthaben erscheint, wäre an genau den Tagen
/// stumm, an denen man ihn am ehesten gebrauchen könnte. Der lokale Vorrat
/// ist deshalb kein Notnagel, sondern die zweite Hälfte des Features – und
/// er kostet keinen Cent.
enum DelightOfflineLibrary {

    // MARK: Auswahl

    /// Alle lokalen Versüßer eines Typs, die noch nicht kürzlich gezeigt
    /// wurden. Ist der Vorrat erschöpft, wird bewusst lieber wiederholt
    /// als gar nichts gezeigt.
    static func items(
        for kind: DelightKind,
        context: DelightContext,
        avoiding: Set<String>,
        now: Date = Date()
    ) -> [DelightItem] {
        let all: [DelightItem]
        switch kind {
        case .speech: all = speech(context: context, now: now)
        case .meme: all = memes(now: now)
        case .funFact: all = funFacts(now: now)
        case .compliment: all = compliments(now: now)
        case .microChallenge: all = challenges(now: now)
        case .fortuneCookie: all = fortunes(now: now)
        case .riddle: all = riddles(now: now)
        case .absurdAward: all = awards(now: now)
        case .poem: all = poems(now: now)
        case .songSpark: all = songs(now: now)
        case .officeWeather: all = weather(context: context, now: now)
        case .horoscope: all = horoscopes(now: now)
        case .fakeNotification: all = notifications(now: now)
        case .tinyQuest: all = quests(now: now)
        case .stickerBurst: all = bursts(now: now)
        case .moodGlow: all = glows(now: now)
        case .soundSpark: all = sounds(now: now)
        case .oracle: all = oracles(now: now)
        case .codename: all = codenames(context: context, now: now)
        }

        let filtered = all.filter { !avoiding.contains($0.stableTextKey) }
        return filtered.isEmpty ? all : filtered
    }

    /// Wählt einen lokalen Versüßer aus mehreren Typen. Wenn möglich wird
    /// ein anderer Typ als der zuletzt gezeigte genommen – sonst wirken
    /// zwei Sprechblasen hintereinander wie ein Fehler.
    static func next(
        kinds: [DelightKind],
        context: DelightContext,
        avoiding: Set<String>,
        differentFrom lastKind: DelightKind?,
        now: Date = Date()
    ) -> DelightItem? {
        guard !kinds.isEmpty else { return nil }
        let candidates = kinds.flatMap { items(for: $0, context: context, avoiding: avoiding, now: now) }
        guard !candidates.isEmpty else { return nil }
        let preferred = candidates.filter { $0.kind != lastKind }
        let pool = preferred.isEmpty ? candidates : preferred
        return pool.randomElement()
    }

    /// Für die Galerie: ein fester Satz Beispiele aller Typen, ohne
    /// Zufall und ohne Abhängigkeit von bereits gezeigten Texten.
    static func samples(context: DelightContext, now: Date = Date()) -> [DelightItem] {
        DelightKind.allCases.compactMap { kind in
            items(for: kind, context: context, avoiding: [], now: now).first
        }
    }

    // MARK: - Worte & Weisheiten

    private static func speech(context: DelightContext, now: Date) -> [DelightItem] {
        var result: [DelightItem] = []
        // Eine kleine Begrüßung, die zur Tageszeit passt. Absichtlich nur
        // eine Handvoll Varianten – sie soll besonders wirken, nicht
        // inflationär.
        if context.hour < 11 {
            result.append(make(.speech,
                body: "Guten Morgen. Die Dateien sind noch da. Das ist schon mal ein guter Anfang.",
                punchline: "Kritz hat nachgesehen.",
                emojis: ["☕️", "👀"], now: now))
        } else if context.hour >= 22 || context.hour < 5 {
            result.append(make(.speech,
                body: "Es ist spät. Die Deadline schläft auch schon. Du darfst mit ihr.",
                punchline: "Nur ein Gedanke.",
                emojis: ["🌙", "😴"], now: now))
        } else {
            result.append(make(.speech,
                body: "Halbzeit der Woche. Oder der Stunde. Ich habe nicht genau hingesehen.",
                punchline: "Aber du machst das gut.",
                emojis: ["✨"], now: now))
        }

        return result + [
            make(.speech, body: "Dein Schreibtisch hat gerade beschlossen, heute nur Kulisse zu sein. Macht er gut.", emojis: ["🪑"], now: now),
            make(.speech, body: "Falls dich jemand fragt: Du bist gerade sehr beschäftigt. Mit wichtigem Kram. Wahrscheinlich.", emojis: ["📎"], now: now),
            make(.speech, body: "Ich habe deine To-do-Liste gesehen. Sie hat sich hinter dem Kaffee versteckt.", punchline: "Sehr verdächtig.", emojis: ["✅", "☕️"], now: now),
            make(.speech, body: "Kurze Durchsage aus der Zentrale: Du machst das gut. Die Zentrale ist ein Keks.", emojis: ["🍪", "📣"], now: now),
            make(.speech, body: "Manchmal ist der beste nächste Schritt ein Schluck Wasser. Oder ein Blick aus dem Fenster.", punchline: "Beides ist erlaubt.", emojis: ["💧", "🪟"], now: now),
            make(.speech, body: "Deine Maus hat sich gemeldet: Sie möchte auch mal gestreichelt werden.", emojis: ["🖱️", "🤍"], now: now),
            make(.speech, body: "Heute ist ein guter Tag, um eine Sache fertig zu machen und drei neue aufzuschreiben. So läuft das ja.", emojis: ["📝"], now: now),
            make(.speech, body: "Ich habe versucht, deine Projektdatei zu lesen. Sie hat mich gebeten, später wiederzukommen.", emojis: ["📁", "🙃"], now: now),
            make(.speech, body: "Wenn Ideen fliegen, brauchst du keinen perfekten Wurf. Nur genug Papier.", emojis: ["📄", "✈️"], now: now),
            make(.speech, body: "Die Datei ‚final_final_v3_echt jetzt‘ fühlt sich von dir gesehen. Sei nett zu ihr.", emojis: ["🫶"], now: now),
            make(.speech, body: "Pssst. Dein innerer Kritiker schläft. Nutze die Stille.", emojis: ["🤫"], now: now),
            make(.speech, body: "Ein kleines Lob vom Kritzelgeist: Deine Speichern-Taste wird artgerecht gehalten.", punchline: "Weiter so.", emojis: ["⌘", "💾"], now: now)
        ]
    }

    private static func funFacts(now: Date) -> [DelightItem] {
        [
            ("Forscher haben herausgefunden: Ein leerer Posteingang ist in Wahrheit nur ein sehr gut getarnter Papierkorb.", "Nicht faktengeprüft. Aber einleuchtend.", ["📥", "🔬"]),
            ("Die durchschnittliche Projektdatei verbringt 12 % ihres Lebens als ‚final_v2‘. Die restlichen 88 % als ‚final_v2_neu‘.", "Die Statistik ist erfunden. Das Gefühl nicht.", ["📁", "📊"]),
            ("Kaffee ist offiziell kein Betriebsmittel. Er verhält sich aber verdächtig so.", "Bitte nicht beim Finanzamt erwähnen.", ["☕️", "🧾"]),
            ("Ein Ordner ohne Unterordner ist wie ein Kühlschrank ohne Türen: irgendwie offen für alles.", "Tiefsinnig. Leicht kühl.", ["🗂️", "❄️"]),
            ("Der Papierkorb ist der einzige Ort im System, an dem Ordnung herrscht. Und selbst da liegt alles kreuz und quer.", "Ein Philosoph unter den Ordnern.", ["🗑️", "🌀"]),
            ("Studien zeigen: 73 % aller Ladebalken sind reine Schauspielerei. Die restlichen 27 % auch.", "Die Studie wurde während eines Ladebalkens erstellt.", ["⏳", "🎭"]),
            ("Der gefährlichste Satz im Projektmanagement lautet: ‚Das können wir doch schnell noch machen.‘", "Schnell ist relativ. Sehr relativ.", ["⚠️", "🏃"]),
            ("Ein Tab ist nur eine Ameise des digitalen Zeitalters. Vierzig Tabs sind ein Staat.", "Mit eigener Verwaltung.", ["🐜", "🖥️"]),
            ("Der Kalender hat eine Superkraft: Er kann ein ganzes Wochenende verschwinden lassen.", "Zauberei oder Terminplanung?", ["📅", "🪄"]),
            ("Dateien mit dem Namen ‚unbenannt‘ leben länger als man denkt. Manche ziehen sogar Kinder groß.", "Bitte nicht füttern.", ["🖼️", "👶"]),
            ("Die perfekte Projektplanung ist ein Gedicht. Die Wirklichkeit hat leider keinen Reim.", "Aber einen guten Rhythmus.", ["📜", "🎵"]),
            ("Ein Post-it kann drei Meetings überleben. Das ist mehr, als die meisten Entscheidungen schaffen.", "Klebrig, aber stabil.", ["🟨", "📌"])
        ].map { make(.funFact, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func compliments(now: Date) -> [DelightItem] {
        [
            ("Du hast heute schon mehr aufgeräumt als manche Menschen in ihrer gesamten Festplattenlaufbahn.", "Das ist ein Kompliment.", ["🧹", "✨"]),
            ("Dein Auge für Details ist so scharf, dass selbst der Papierkorb Respekt hat.", "Der Papierkorb hat es mir persönlich gesagt.", ["🔍", "🗑️"]),
            ("Du bist der Typ Mensch, der einen Ordner ‚Sonstiges‘ hat – und weiß, was drin ist.", "Das ist selten. Wirklich.", ["📂", "🧠"]),
            ("Irgendwer da draußen hat Glück, dass du seine Projekte managst. Vielleicht solltest du dir das selbst mal sagen.", "Ich sag es hiermit.", ["🤍", "🌍"]),
            ("Du machst aus drei Kaffeepausen und zwei Deadlines eine funktionierende Woche. Das ist eine Kunstform.", "Ohne Publikum. Noch.", ["☕️", "🎨"]),
            ("Deine Geduld mit Software ist beeindruckend. Ich würde schon längst gegen einen Drucker treten.", "Bitte nicht. Drucker sind empfindlich.", ["🖨️", "🧘"]),
            ("Du hast heute schon etwas geschafft, das gestern noch unmöglich aussah. Und du hast es nicht mal erwähnt.", "Bescheidenheit ist auch eine Kunst.", ["🏔️", "🏅"]),
            ("Kreativ, organisiert und gelegentlich von Tab-Explosionen umgeben – eine sehr gute Mischung.", "Der Mensch ist die Mitte.", ["💥", "🧩"]),
            ("Dein zukünftiges Ich wird dir für das danken, was du heute wegsortierst.", "Es steht schon bereit. Mit Kaffee.", ["⏭️", "🙏"]),
            ("Du bist die Person, die den Gruppenchat mit ‚Hat jemand den Link?‘ rettet. Held der Gegenwart.", "Ohne Umhang. Aber mit Lesezeichen.", ["🦸", "🔗"]),
            ("Deine Projektnamen sind besser als die von manchen Filmen. Das sagt jemand, der nie ins Kino kommt.", "Weil ich im Ordner wohne.", ["🎬", "🍿"]),
            ("Du hast eine seltene Gabe: Du weißt, wann eine Sache fertig genug ist.", "Das ist wertvoller als perfekt.", ["🎯", "🤍"])
        ].map { make(.compliment, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func notifications(now: Date) -> [DelightItem] {
        [
            ("SYSTEMHINWEIS: Deine Kaffeetasse wurde zuletzt vor 42 Minuten bewegt. Bitte prüfen.", "Dringlichkeit: mittel bis milde.", ["☕️", "🚨"]),
            ("WICHTIG: Der innere Schweinehund läuft noch im Hintergrund. Er frisst keine Leistung, aber Nerven.", "Tippen Sie auf ‚Ignorieren‘.", ["🐕", "⚠️"]),
            ("Meldung von der Fensterseite: Draußen ist Wetter. Ich wiederhole: Draußen ist Wetter.", "Bitte nicht alle auf einmal nachsehen.", ["🪟", "🌤️"]),
            ("Achtung: Die Zwischenablage ist voll mit etwas, das du bestimmt noch brauchst. Seit drei Tagen.", "Speicherplatz: ausreichend. Relevanz: unklar.", ["📋", "⏰"]),
            ("Update verfügbar: Dein Gehirn möchte heute lieber Bilder als Tabellen. Bitte neu starten.", "Neustart dauert etwa einen Kaffee.", ["🧠", "🔄"]),
            ("Fehler 404: Der perfekte Zeitpunkt wurde nicht gefunden. Versuche es mit ‚jetzt einfach anfangen‘.", "Empfohlene Maßnahme: anfangen.", ["🚫", "▶️"]),
            ("Ihr Drucker hat sich gemeldet. Er möchte nur reden. Bitte ignorieren.", "Er hat schon wieder Papier in der Hand.", ["🖨️", "💬"]),
            ("Systemcheck: 1 Person, 0 Kaffee, 14 offene Tabs. Prognose: kreativ.", "Status: stabil instabil.", ["📊", "🌀"]),
            ("Warnung: Ein Meeting hat bemerkt, dass du eigentlich arbeiten wolltest.", "Es hat sich hinter einem Kalendereintrag versteckt.", ["🚨", "📅"]),
            ("Deine Tastatur meldet erhöhten Kaffeekonsum in der Nähe. Sie ist besorgt, nicht sauer.", "Bitte kurz streicheln.", ["⌨️", "☕️"]),
            ("Speicher voll? Nein. Nur die Luftfeuchtigkeit aus guten Ideen.", "Bitte lüften.", ["💾", "💨"]),
            ("Die Datei ‚Unbenannt 7‘ wurde befördert. Sie darf jetzt mit den großen Ordnern mitlaufen.", "Herzlichen Glückwunsch.", ["📁", "🎉"])
        ].map { make(.fakeNotification, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func weather(context: DelightContext, now: Date) -> [DelightItem] {
        [
            make(.officeWeather,
                 body: "Büro-Wetter am \(context.weekday): Leichte Papierwolken, gegen Nachmittag aufziehende Deadlines. Aussicht: machbar.",
                 punchline: "Wind aus Richtung Kaffeemaschine.",
                 emojis: ["🌤️", "📄"], now: now),
            make(.officeWeather,
                 body: "Heute: Wechselhaft zwischen ‚Ich hab’s‘ und ‚Wo war die Datei?‘. Abendliche Klarheit möglich.",
                 punchline: "Regenwahrscheinlichkeit: 60 % in der Zwischenablage.",
                 emojis: ["🌦️", "📁"], now: now),
            make(.officeWeather, body: "Lage: Ein Hoch über dem Posteingang, ein Tief über dem Kalender. Dazwischen: du.", punchline: "Aussichten: stabil kreativ.", emojis: ["🌞", "📅"], now: now),
            make(.officeWeather, body: "Wetterlage: 60 % Motivation, 30 % Koffein, 10 % Restchaos. Perfekte Mischung.", punchline: "Bitte gut durchmischen.", emojis: ["☕️", "🎨"], now: now),
            make(.officeWeather, body: "Büro-Barometer: Eine Kreativfront zieht auf. Halte Stifte und Snacks bereit.", punchline: "Dauer: bis zum nächsten Ladebalken.", emojis: ["✏️", "🍫"], now: now),
            make(.officeWeather, body: "Aussichten: Ein sonniger Fleck auf dem Schreibtisch. Der Rest ist Verhandlungssache.", punchline: "UV-Schutz: nicht nötig.", emojis: ["🪟", "😎"], now: now),
            make(.officeWeather, body: "Heute Nacht: sternenklar. Tagsüber: Tabellennebel. Gegen Abend: Feierabend.", punchline: "Sichtweite: eine Tasse weit.", emojis: ["🌙", "📊"], now: now),
            make(.officeWeather, body: "Warnung vor glatten Böden: Der Boden ist frisch gewischt. Deine Socken sind es nicht.", punchline: "Bitte kleine Schritte.", emojis: ["🧦", "⚠️"], now: now),
            make(.officeWeather, body: "Luftdruck im Raum: leicht erhöht durch einen ungespeicherten Text. Bitte einmal speichern.", punchline: "Danach ist die Aussicht besser.", emojis: ["💾", "🌤️"], now: now)
        ]
    }

    private static func horoscopes(now: Date) -> [DelightItem] {
        [
            ("Krebs: Heute stehen die Zeichen auf Aufräumen. Nicht alles. Nur das eine Ding.", "Das eine Ding. Du weißt, welches.", ["♋️", "🧹"]),
            ("Löwe: Dein Auftritt heute: ein gut getimtes ‚Ich schicke es später‘. Sei trotzdem mutig.", "Die Sterne finden dich unterhaltsam.", ["♌️", "🎭"]),
            ("Jungfrau: Perfektion ist ein Gerücht. Aber deine Ebenen sind gut benannt.", "Das ist mehr, als man von Sternen erwarten darf.", ["♍️", "📚"]),
            ("Waage: Du wirst heute zwischen zwei Optionen wählen. Beide sind okay. Nimm die mit weniger Klicks.", "Die Sterne zählen Klicks.", ["♎️", "⚖️"]),
            ("Skorpion: Geheimnisvolle Kräfte sind am Werk. Es ist dein Kaffee.", "Er wirkt nur so mysteriös.", ["♏️", "☕️"]),
            ("Schütze: Fernweh? Dein Browserverlauf kennt den Weg. Deine Deadline auch.", "Die Sterne raten zu einem Tab weniger.", ["♐️", "🧭"]),
            ("Steinbock: Disziplin ist da. Die Ausrede auch. Lass die Disziplin gewinnen.", "Sie hat heute Heimvorteil.", ["♑️", "🏆"]),
            ("Fische: Deine Ideen sind heute besonders flüssig. Bitte nicht verschütten.", "Ein Untersetzer hilft.", ["♓️", "💧"]),
            ("Wassermann: Ungewöhnliche Lösungen sind gefragt. Ja, auch die mit dem Post-it.", "Die Sterne lieben Post-its.", ["♒️", "🟨"]),
            ("Zwillinge: Zwei Gedanken, ein Kopf. Einer davon hat recht. Der andere darf mitspielen.", "Beide bekommen einen Stuhl.", ["♊️", "💭"]),
            ("Widder: Heute ist ein guter Tag für einen ersten Schritt. Der zweite ergibt sich.", "Die Sterne gehen davon aus.", ["♈️", "👟"]),
            ("Stier: Ruhe ist keine Faulheit. Sie ist Teil des Plans.", "Ein sehr guter Plan.", ["♉️", "🛋️"])
        ].map { make(.horoscope, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func oracles(now: Date) -> [DelightItem] {
        [
            "Ja. Aber erst nach dem Kaffee.",
            "Nein. Frag morgen noch einmal.",
            "Vielleicht. Das ist mehr, als du dachtest.",
            "Die Zeichen sagen: Fang einfach an.",
            "Sehr wahrscheinlich. Das Universum mag deinen Ordner.",
            "Heute nicht. Aber die Idee ist gut.",
            "Frag dein zukünftiges Ich. Es antwortet gerade nicht.",
            "Ja, aber leise.",
            "Die Antwort liegt in der dritten Datei von links.",
            "Es kommt darauf an. Auf was? Auf dich.",
            "Die Sterne nicken. Ein Stern hat sich verschluckt.",
            "Nicht jetzt. Aber bald. Sehr bald. Vermutlich."
        ].map {
            make(.oracle, body: $0, title: "Kritz-Orakel",
                 punchline: "Stell dir eine Ja/Nein-Frage – dann klick.",
                 emojis: ["🔮", "👁️"], now: now)
        }
    }

    private static func codenames(context: DelightContext, now: Date) -> [DelightItem] {
        let names = [
            "Operation Leuchtstab", "Projekt Silberner Keks", "Mission Papierflieger",
            "Codename: Kaffeefleck", "Operation Letzter Klick", "Projekt Bürokatze",
            "Mission Nachtzug", "Codename: Klebezettel", "Operation Leiser Donnerstag",
            "Projekt Taschenlampe", "Mission Sofakissen", "Codename: Grüner Stift",
            "Operation Wolke sieben", "Projekt Doppelklick", "Mission Kekskrümel"
        ]
        return names.map { name in
            make(.codename,
                 body: "Ab heute trägt dein \(context.weekday) den Decknamen ›\(name)‹. Streng geheim.",
                 punchline: "Bitte nur im Flüsterton verwenden.",
                 emojis: ["🕵️", "🏷️"], now: now)
        }
    }

    // MARK: - Überraschungen

    private static func memes(now: Date) -> [DelightItem] {
        let seeds: [(String, String, String, [String])] = [
            ("WENN DER EXPORT", "ENDLICH OHNE FEHLER DURCHLÄUFT", "office celebration desk", ["🎉", "🖥️"]),
            ("ICH, WENN ICH „KURZ NOCH WAS FERTIG MACHE“", "DREI STUNDEN SPÄTER", "night office desk lamp", ["🌙", "⏰"]),
            ("MEIN POSTEINGANG", "UND ICH: SIEHT GUT AUS", "empty inbox desk", ["📥", "🙈"]),
            ("DAS PROJEKT", "WIR SIND SO WEIT", "mountain summit landscape", ["🏔️", "🚩"]),
            ("DIE DATEI HEISST „FINAL“", "UND AUCH DIE DREI DAVOR", "stack of paper documents", ["📚", "😵"]),
            ("KAFFEE NUMMER 3", "ICH BIN UNBESIEGBAR", "coffee cup on desk", ["☕️", "💪"]),
            ("ICH: NUR KURZ DEN ORDNER AUFRÄUMEN", "DER ORDNER: VIEL GLÜCK", "messy creative desk", ["🗂️", "🌪️"]),
            ("DEADLINE", "WIR HATTEN EINEN DEAL", "clock on office wall", ["⏰", "🤝"]),
            ("MEIN INNERER MONK", "BEIM ANBLICK DER EBENEN", "graphic design workspace", ["🎨", "🧘"]),
            ("ICH, WENN DIE KI", "AUF ANHIEB FUNKTIONIERT", "robot toy on desk", ["🤖", "✨"]),
            ("DAS MEETING", "HÄTTE EINE E-MAIL SEIN KÖNNEN", "empty meeting room", ["📅", "✉️"]),
            ("MEINE AUSREDEN", "HABEN AUCH HOMEOFFICE", "cat on keyboard", ["🐈", "💻"])
        ]
        return seeds.map { seed in
            make(.meme,
                 body: "\(seed.0) – \(seed.1)",
                 title: "Kritzelmeme",
                 emojis: seed.3,
                 memeTop: seed.0,
                 memeBottom: seed.1,
                 imageQuery: seed.2,
                 now: now)
        }
    }

    private static func awards(now: Date) -> [DelightItem] {
        [
            ("Preis der Woche: ‚Beste Ausrede für einen weiteren Kaffee‘ – geht an dich. Herzlichen Glückwunsch.", "Die Urkunde ist leider schon im Papierkorb.", ["🏅", "☕️"]),
            ("Kritz vergibt heute den ‚Goldenen Papierclip‘ für heldenhaftes Scrollen.", "Bitte verbeug dich kurz. Niemand sieht es.", ["📎", "🥇"]),
            ("Auszeichnung ‚Mut zur leeren Tabelle‘ – verliehen an eine Person, die einfach angefangen hat. Du.", "Das war mutig. Ehrlich.", ["📊", "🦁"]),
            ("Der ‚Leise-Tastatur-Preis‘ geht an alle, die heute noch nicht gegen die Tastatur geschlagen haben. Weiter so.", "Bitte nicht üben.", ["⌨️", "🤫"]),
            ("Sonderpreis ‚Kreative Umwege‘: für den elegantesten Weg, eine Aufgabe auf morgen zu verschieben.", "Die Jury war beeindruckt.", ["🗺️", "😇"]),
            ("Der ‚Endlich-fertig-Orden‘ am Band der aufgeräumten Zwischenablage. Du hast ihn dir verdient. Vermutlich.", "Bitte nicht nachprüfen.", ["🎖️", "📋"]),
            ("Publikumspreis: ‚Beste Nebenrolle in einem Meeting, das auch eine E-Mail hätte sein können‘.", "An dir führt kein Weg vorbei.", ["🎭", "📧"]),
            ("Kritz ehrt dich mit dem ‚Stern des kleinen Fortschritts‘. Er leuchtet im Dunkeln. Natürlich.", "Kleine Schritte zählen doppelt.", ["⭐️", "🌑"]),
            ("‚Goldener Radiergummi‘ für vorbildliches Korrigieren ohne Selbstzweifel. Bitte weiterradieren.", "Fehler sind auch nur Entwürfe.", ["✏️", "🧽"]),
            ("Preis für die ‚beste Nutzung eines leeren Blatts‘: Du hast es nicht vollgeschrieben. Das ist auch eine Leistung.", "Die Jury ist verwirrt, aber gerührt.", ["📄", "🤍"])
        ].map { make(.absurdAward, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func poems(now: Date) -> [DelightItem] {
        [
            make(.poem, body: "Papier und Kaffee,\nein Klick und noch einer.\nDie Idee kommt später,\naber sie kommt.", punchline: "Für dich, ungefragt.", emojis: ["📄", "☕️"], now: now),
            make(.poem, body: "Ein Ordner, ein Traum,\nein Doppelklick im Nebel.\nDer Ladebalken singt\nsein leises Lied.", punchline: "Kritz hört mit.", emojis: ["🗂️", "🎵"], now: now),
            make(.poem, body: "Heute nicht alles.\nNur das, was dich weiterbringt.\nDer Rest darf warten.", punchline: "Der Rest ist einverstanden.", emojis: ["🌱", "🤍"], now: now),
            make(.poem, body: "Zwischen zwei Tabs\nliegt ein ganzes Universum.\nDu nennst es ‚später‘.", punchline: "Das Universum nennt es ‚jetzt‘.", emojis: ["✨", "🖥️"], now: now),
            make(.poem, body: "Der Stift ist müde,\ndie Idee noch wach.\nEin guter Moment,\num beides zu versöhnen.", punchline: "Kritz vermittelt.", emojis: ["✏️", "🌙"], now: now),
            make(.poem, body: "Kein perfekter Plan,\nnur ein nächster kleiner Schritt.\nDer reicht für heute.", punchline: "Morgen sehen wir weiter.", emojis: ["👣", "🌤️"], now: now),
            make(.poem, body: "Summ, kleiner Rechner.\nIch mache weiter.\nIrgendwo entsteht\naus Klicks ein Bild.", punchline: "Geduld ist ein Werkzeug.", emojis: ["🎨", "🤖"], now: now),
            make(.poem, body: "Die Liste ist lang,\ndoch du bist länger.\nNimm dir ein Stück\nund kau es in Ruhe.", punchline: "Kein Kauen nötig. Nur Anfangen.", emojis: ["📋", "🍰"], now: now)
        ]
    }

    private static func songs(now: Date) -> [DelightItem] {
        let seeds: [(String, String, [String])] = [
            ("Klick mich an, ich bin bereit,\nein kleiner Beat für deine Zeit.", "Pixel-Pop",
             ["C4", "E4", "G4", "A4", "C5", "G4", "E4"]),
            ("Drei Sekunden Mut,\ndann ist der Tag im Fluss.", "Büro-Jazz",
             ["D4", "G4", "A4", "C5", "A4", "G4"]),
            ("Kein großes Finale,\nnur ein leiser Anfang.", "Lo-Fi",
             ["C4", "E4", "G4", "E5", "D5", "C5"]),
            ("Papier, Kaffee, ein bisschen Glück,\nder Rest ergibt sich Stück für Stück.", "Schlager ohne Schlager",
             ["C4", "D4", "E4", "G4", "E4", "D4"]),
            ("Ich hab keinen Plan,\naber einen guten Refrain.", "Indie",
             ["A4", "C5", "D5", "E5", "D5", "A4"]),
            ("Mach mal Pause, mach mal laut,\nheute bist du der Applaus.", "Disco",
             ["G4", "A4", "C5", "D5", "E5", "G5", "E5"]),
            ("Ein kleiner Klick, ein leiser Ton,\nund plötzlich hat der Tag einen Song.", "Bossa Nova",
             ["E4", "G4", "A4", "C5", "B4", "A4"])
        ]
        return seeds.map {
            make(.songSpark, body: $0.0, punchline: $0.1, emojis: ["🎵", "🎧"], notes: $0.2, now: now)
        }
    }

    private static func fortunes(now: Date) -> [DelightItem] {
        [
            "Du wirst heute eine Datei finden, die du längst aufgegeben hattest.",
            "Ein kleiner Schritt jetzt erspart dir später drei große Schritte.",
            "Die nächste gute Idee wartet hinter einem Fenster, nicht hinter einem Tab.",
            "Wer fragt, bekommt Antworten. Wer nicht fragt, bekommt E-Mails.",
            "Heute ist ein guter Tag, um etwas Unfertiges fertig zu machen.",
            "Dein zukünftiges Ich schickt dir einen Daumen hoch. Er ist noch unterwegs.",
            "Ein Nein zur falschen Aufgabe ist ein Ja zu deiner Kreativität.",
            "Die perfekte Lösung ist meistens die zweite. Die erste war nur Aufwärmen.",
            "Du wirst heute etwas lernen, das du morgen nicht mehr brauchst. So ist das mit dem Lernen.",
            "Glück ist ein Ordner, den man selbst anlegt.",
            "Ein guter Kaffee ist kein Plan. Aber er hilft beim Planen.",
            "Was du heute liegen lässt, liegt morgen auch noch da. Das ist beruhigend."
        ].map { make(.fortuneCookie, body: $0, emojis: ["🥠", "🍀"], now: now) }
    }

    // MARK: - Zum Mitmachen

    private static func riddles(now: Date) -> [DelightItem] {
        let seeds: [(String, [String], Int, String)] = [
            ("Was wird größer, je mehr man davon wegnimmt?",
             ["Ein Loch", "Ein Berg", "Ein Kaffee"], 0,
             "Ein Loch. Logik ist ein Hobby."),
            ("Was hat Zähne, aber keinen Mund?",
             ["Ein Reißverschluss", "Ein Kamm", "Eine Deadline"], 1,
             "Ein Kamm. Die Deadline hat keine Zähne, nur Termine."),
            ("Was kann man brechen, ohne es anzufassen?",
             ["Ein Versprechen", "Ein Stift", "Ein Fenster"], 0,
             "Ein Versprechen. Bitte vorsichtig damit umgehen."),
            ("Was wird nass, während es trocknet?",
             ["Ein Handtuch", "Ein Keks", "Ein Monitor"], 0,
             "Ein Handtuch. Es arbeitet daran, dabei feucht zu werden."),
            ("Was hat einen Kopf, aber kein Gesicht?",
             ["Ein Bleistift", "Ein Keks", "Eine Maus"], 0,
             "Ein Bleistift. Sein Gesicht ist die Spitze."),
            ("Welche Ecke hat keine Ecken?",
             ["Die runde Ecke", "Die Büroecke", "Die Essecke"], 0,
             "Die runde Ecke. Sie wurde weggefeilt."),
            ("Was kann man hören, ohne Ohren?",
             ["Ein Echo", "Ein Versprechen", "Ein Post-it"], 1,
             "Ein Versprechen. Man hört es manchmal noch Jahre später."),
            ("Was ist voller Löcher und hält trotzdem Wasser?",
             ["Ein Schwamm", "Ein Eimer", "Ein Papierkorb"], 0,
             "Ein Schwamm. Ein sehr geduldiger Kollege.")
        ]
        return seeds.map {
            make(.riddle, body: $0.0, punchline: "Drei Optionen. Eine ist richtig.",
                 emojis: ["🧠", "❓"], options: $0.1, answerIndex: $0.2, answer: $0.3, now: now)
        }
    }

    private static func challenges(now: Date) -> [DelightItem] {
        [
            ("Streck beide Arme über den Kopf und gähne so theatralisch, dass der Nachbar neidisch wird.", "Sauerstoff ist wieder da. Weiter geht’s.", ["🙆", "🥱"]),
            ("Räume drei Dinge von deinem Schreibtisch an ihren Platz. Nur drei.", "Mehr Ordnung als vorher. Das zählt.", ["🗂️", "3️⃣"]),
            ("Trink ein Glas Wasser. Ja, jetzt. Kritz hat es gesehen.", "Hydration erfolgreich. Kritz nickt anerkennend.", ["💧", "👀"]),
            ("Schreibe die nächste Aufgabe auf einen Zettel, statt sie im Kopf zu behalten.", "Dein Kopf hat jetzt einen Platz frei.", ["📝", "🧠"]),
            ("Sieh 20 Sekunden aus dem Fenster und suche etwas Grünes.", "Grün gefunden. Kreativität ist ein Vogel, kein Aktenkoffer.", ["🪟", "🌿"]),
            ("Sag laut ‚Das schaffe ich‘ – mit Überzeugung.", "Überzeugung registriert. Die Welt ist noch dran.", ["💪", "📣"]),
            ("Schließe einen Tab, den du seit gestern nicht gebraucht hast.", "Ein Tab weniger. Ein Seelenfrieden mehr.", ["❌", "🖥️"]),
            ("Sortiere deine Fenster: links Arbeit, rechts Inspiration. Oder umgekehrt.", "Ordnung im Bild. Ordnung im Kopf.", ["🪟", "🧩"]),
            ("Mache 10 Sekunden lang gar nichts. Kein Handy, kein Tab, kein Gedanke an Tabellen.", "Pause abgeschlossen. Kritz war auch still. Fast.", ["⏸️", "🤫"]),
            ("Lege den Stift, der nicht schreibt, beiseite. Er darf gehen.", "Ein würdiger Abschied.", ["✏️", "👋"])
        ].map { make(.microChallenge, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    private static func quests(now: Date) -> [DelightItem] {
        [
            ("Finde die älteste Datei auf deinem Schreibtisch und gib ihr einen würdigen Namen.", "Ein neuer Name, ein neues Leben.", ["📜", "🏷️"]),
            ("Benenne einen Ordner, der schon lange ‚neu‘ heißt, endlich um.", "Er hat sich gefreut.", ["📁", "✏️"]),
            ("Lösche eine Datei, von der du heimlich weißt, dass sie niemand braucht.", "Erleichterung freigeschaltet.", ["🗑️", "🕊️"]),
            ("Schreibe den ersten Satz der E-Mail, die du seit drei Tagen aufschiebst.", "Der erste Satz ist der schwerste. Du hast ihn.", ["✉️", "🏁"]),
            ("Mach ein Foto von deinem Schreibtisch. Du darfst es behalten. Als Beweis.", "Dokumentiert. Für die Nachwelt.", ["📷", "🪑"]),
            ("Suche eine Datei, die ‚unbenannt‘ heißt, und taufe sie.", "Namensgebung abgeschlossen.", ["🖼️", "💧"]),
            ("Räume den Papierstapel auf die andere Seite des Schreibtischs. Psychologie!", "Die Wissenschaft ist begeistert.", ["📚", "🔄"]),
            ("Öffne den Kalender und trage 15 Minuten ‚Nichts‘ ein.", "Ein Termin, der sich wirklich lohnt.", ["📅", "🧘"]),
            ("Schließe ein Fenster, das du nur aus Gewohnheit offen hast.", "Frische Luft für den Prozessor.", ["🪟", "💨"]),
            ("Schicke einer Person einen kurzen Dank für etwas, das sie vor Wochen getan hat.", "Gute Taten reisen langsam, aber an.", ["🙏", "💌"])
        ].map { make(.tinyQuest, body: $0.0, punchline: $0.1, emojis: $0.2, now: now) }
    }

    // MARK: - Für die Augen

    private static func bursts(now: Date) -> [DelightItem] {
        [
            ("Kritz hat Konfetti gefunden. Es musste raus.", ["🎉", "✨", "🎊"]),
            ("Irgendetwas ist gerade gut gelaufen. Kritz feiert vorsorglich.", ["🥳", "🎈", "⭐️"]),
            ("Ein kleiner Applaus für den Moment. Kein Grund nötig.", ["👏", "✨", "🤍"]),
            ("Die Sticker-Kiste ist umgefallen. Kritz war es nicht.", ["🌈", "🦄", "💫"]),
            ("Feierabend-Gefühl, mitten am Tag. Kritz verteilt Glitzer.", ["🎇", "🍀", "💛"]),
            ("Ein unsichtbares Publikum klatscht. Du kannst es hören, wenn du willst.", ["👏", "🎭", "✨"]),
            ("Kritz hat einen guten Klick gehört. Weiter so.", ["🖱️", "🎊", "💥"]),
            ("Konfetti für alle, die gerade weitermachen.", ["🎉", "🫶", "🌟"])
        ].map { make(.stickerBurst, body: $0.0, emojis: $0.1, now: now) }
    }

    private static func glows(now: Date) -> [DelightItem] {
        [
            ("Blaue Stunde. Auch wenn es draußen anders aussieht.", ["#A8DADC", "#F1FAEE", "#1D3557"]),
            ("Ein kurzes Lichtbad in Sonnenuntergang. Bitte nicht bewegen.", ["#FFD6A5", "#FF8C61", "#5B2333"]),
            ("Waldgrün für den nächsten Gedanken.", ["#CDEAC0", "#7FB069", "#1E3A28"]),
            ("Zitronenlicht. Der Tag ist noch nicht vorbei.", ["#FFF3B0", "#F2C14E", "#3F2E00"]),
            ("Ein Hauch Rosé für die Kreativität.", ["#FFE5EC", "#FF8FA3", "#4A1E2B"]),
            ("Mitternachtsblau. Für alle, die im Dunkeln gut sehen.", ["#B8C0FF", "#3F37C9", "#0B0A1F"]),
            ("Kupfer für den Feierabend, der noch nicht ganz da ist.", ["#F4D1AE", "#C97B3D", "#3A1F0F"])
        ].map {
            make(.moodGlow, body: $0.0, punchline: "Ein Moment Licht, dann weiter.", emojis: ["✨"], palette: $0.1, now: now)
        }
    }

    private static func sounds(now: Date) -> [DelightItem] {
        let seeds: [(String, String, [String])] = [
            ("Ein kleiner Arpeggio-Gruß aus der Zentrale.", "Ohrwurm-Fragment", ["C4", "E4", "G4", "C5", "G4", "E4"]),
            ("Drei Töne für den nächsten Klick.", "Klick-Chor", ["G4", "A4", "D5"]),
            ("Ein leises Ding für ein leises Weiter.", "Zimmerlautstärke", ["E4", "G4", "B4", "E5"]),
            ("Kritz hat einen Vogel gehört und ihn vertont.", "Feder-Funk", ["D5", "A4", "C5", "G4", "E4"]),
            ("Kleine Fanfare für eine kleine Sache.", "Taschen-Fanfare", ["C5", "C5", "G4", "A4", "C5"]),
            ("Ein Ton, der sich entschuldigt, dass er so kurz ist.", "Miniatur", ["A4", "G4", "E4"])
        ]
        return seeds.map {
            make(.soundSpark, body: $0.0, punchline: $0.1, emojis: ["🎹", "🎶"], notes: $0.2, now: now)
        }
    }

    // MARK: - Baukasten

    private static func make(
        _ kind: DelightKind,
        body: String,
        title: String? = nil,
        punchline: String? = nil,
        emojis: [String] = [],
        palette: [String] = [],
        memeTop: String? = nil,
        memeBottom: String? = nil,
        imageQuery: String? = nil,
        options: [String] = [],
        answerIndex: Int? = nil,
        answer: String? = nil,
        notes: [String] = [],
        now: Date
    ) -> DelightItem {
        DelightItem(
            kind: kind,
            title: title ?? kind.title,
            body: body,
            punchline: punchline,
            emojis: emojis,
            palette: palette.isEmpty ? kind.defaultPalette : palette,
            memeTop: memeTop,
            memeBottom: memeBottom,
            imageQuery: imageQuery,
            options: kind == .fortuneCookie ? fortuneNumbers(seed: body) : options,
            answerIndex: answerIndex,
            answer: answer,
            notes: notes,
            source: .offline,
            createdAt: now)
    }

    private static func fortuneNumbers(seed: String) -> [String] {
        var random = DelightRandom(seed: seed)
        var numbers: [Int] = []
        while numbers.count < 6 {
            let value = 1 + random.int(below: 99)
            if !numbers.contains(value) { numbers.append(value) }
        }
        return numbers.sorted().map(String.init)
    }
}
