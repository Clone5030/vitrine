// Requests in the languages of SGDJPhrases.m, each with what is to be understood. All of them are made up.
#import "phrases.h"
#import "Shared/VitrineDJ/SGDJRequest.h"

static int sFailed;
#define CHECK(ok, ...) do { BOOL ok_ = (ok); if (!ok_) sFailed++; printf("%s  ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); } while (0)

static NSString *understood(NSString *ask, NSArray *languages) {
    SGDJRequest *r = SGDJReadIn(ask, languages);
    NSMutableArray *parts = [NSMutableArray array];
    if (r.queue) [parts addObject:@"queue"];
    if (r.again) [parts addObject:@"again"];
    if (r.liked) [parts addObject:@"liked"];
    if (r.playing) [parts addObject:@"this"];
    if (r.kind) [parts addObject:@[@"", @"familiar", @"new", @"", @"popular"][r.kind.unsignedIntegerValue]];
    if (r.change) [parts addObject:@"more"];
    else if (r.mood) [parts addObject:@"mood"];
    if (r.like) [parts addObject:@"like"];
    if (r.words) [parts addObject:r.words];
    if (r.without) [parts addObject:[@"without " stringByAppendingString:r.without]];
    return parts.count ? [parts componentsJoinedByString:@" "] : @"anything";
}

int DJPhraseChecks(void) {
    NSDictionary<NSString *, NSArray<NSArray<NSString *> *> *> *all = @{
        @"es": @[@[@"oye dj, pon bachata", @"bachata"], @[@"pon el álbum Hello", @"Hello"], @[@"pon Hello después de esta", @"queue Hello"], @[@"no me gusta Drake", @"without Drake"], @[@"añade esto a la cola", @"queue again"], @[@"música de los ochenta", @"música de los ochenta"], @[@"música de fondo", @"música de fondo"], @[@"canciones de Shakira y Karol G", @"Shakira y Karol G"], @[@"pon Vamos a la Playa", @"Vamos a la Playa"], @[@"pon Dame Tu Cosita", @"Dame Tu Cosita"], @[@"Algo nuevo", @"new"], @[@"pon algo nuevo", @"new"], @[@"música que no conozca", @"new"], @[@"mis favoritas", @"familiar"], @[@"canciones que conozco", @"familiar"], @[@"los éxitos del momento", @"popular"],
                 @[@"pon música", @"anything"], @[@"sorpréndeme", @"anything"], @[@"canciones que me gustan", @"liked"], @[@"algo como esto", @"this"], @[@"más como esta canción", @"this"],
                 @[@"reggaetón sin Bad Bunny", @"reggaetón without Bad Bunny"], @[@"sin Bad Bunny", @"without Bad Bunny"], @[@"todo menos Drake", @"anything without Drake"], @[@"algo nuevo pero sin Drake", @"new without Drake"],
                 @[@"más tranquilo", @"more tranquilo"], @[@"algo más movido", @"more movido"], @[@"más Shakira", @"Shakira"], @[@"canciones de Rosalía", @"Rosalía"], @[@"algo como Radiohead", @"like Radiohead"], @[@"música parecida a Soda Stereo", @"like Soda Stereo"],
                 @[@"¿puedes poner algo de jazz, por favor?", @"jazz"], @[@"jazz sin letra", @"jazz instrumental"], @[@"música triste", @"mood música triste"], @[@"pon Hello en la cola", @"queue Hello"], @[@"añade esta canción a la cola", @"queue again"],
                 @[@"rock de los 80", @"rock de los 80"], @[@"canciones de los 80", @"canciones de los 80"], @[@"canciones de amor", @"mood amor"], @[@"songs like Radiohead", @"like Radiohead"], @[@"something new", @"new"], @[@"hey dj play some Drake", @"Drake"],
                 @[@"Hola, pon algo de jazz", @"jazz"], @[@"una canción de Rosalía", @"Rosalía"], @[@"pon un tema de Shakira", @"Shakira"], @[@"una canción que no conozca", @"new"], @[@"escuchar a Shakira", @"Shakira"], @[@"pon a Shakira", @"Shakira"], @[@"canciones de La Ley", @"La Ley"], @[@"canciones de la Rosalía", @"Rosalía"], @[@"canciones de Sin Bandera", @"Sin Bandera"], @[@"pon Hello después", @"queue Hello"], @[@"pon Hasta Luego", @"Hasta Luego"], @[@"no quiero escuchar a Drake", @"without Drake"], @[@"no pongas reggaetón", @"without reggaetón"], @[@"música sin parar", @"anything"], @[@"más canciones así", @"this"], @[@"me apetece jazz", @"jazz"], @[@"otra canción", @"anything"], @[@"pon la canción Hello", @"Hello"], @[@"algo triste", @"mood algo triste"]],
        @"pt": @[@[@"e aí DJ, toca samba", @"samba"], @[@"toca Hello depois dessa", @"queue Hello"], @[@"não quero mais ouvir Anitta", @"without Anitta"], @[@"toca a música Deixa", @"Deixa"], @[@"toca a música da Anitta", @"Anitta"], @[@"Da Baby", @"Da Baby"], @[@"toca Vamos Fugir", @"Vamos Fugir"], @[@"algo novo", @"new"], @[@"toca uma música que eu não conheço", @"new"], @[@"músicas que eu conheço", @"familiar"], @[@"as mais tocadas", @"popular"], @[@"toca uma música", @"anything"], @[@"músicas curtidas", @"liked"],
                 @[@"algo assim", @"this"], @[@"algo parecido com essa música", @"this"], @[@"funk sem Anitta", @"funk without Anitta"], @[@"tudo menos sertanejo", @"anything without sertanejo"], @[@"algo mais calmo", @"more calmo"], @[@"mais animada", @"more animada"],
                 @[@"músicas da Anitta", @"Anitta"], @[@"algo tipo Coldplay", @"like Coldplay"], @[@"toca um pouco de samba, por favor", @"samba"], @[@"jazz sem voz", @"jazz instrumental"], @[@"coloca Hello na fila", @"queue Hello"], @[@"coloca essa música na fila", @"queue again"],
                 @[@"Oi, toca samba", @"samba"], @[@"uma música da Anitta", @"Anitta"], @[@"toca uma do Djavan", @"Djavan"], @[@"toca a Anitta", @"Anitta"], @[@"toca o Djavan", @"Djavan"], @[@"toca o que está em alta", @"popular"], @[@"músicas que eu gosto", @"liked"], @[@"toca Hello depois", @"queue Hello"], @[@"não quero Drake", @"without Drake"], @[@"não toca funk", @"without funk"], @[@"por amor", @"por amor"]],
        @"fr": @[@[@"hé DJ, mets du jazz", @"jazz"], @[@"mets Hello après celle-ci", @"queue Hello"], @[@"je ne veux plus de Stromae", @"without Stromae"], @[@"du rap, pas de Jul", @"rap without Jul"], @[@"mets Ne me quitte pas de Jacques Brel", @"Ne me quitte pas de Jacques Brel"], @[@"mets Ça plane pour moi", @"Ça plane pour moi"], @[@"mets la chanson Dernière danse", @"Dernière danse"], @[@"mets La chanson des vieux amants", @"La chanson des vieux amants"], @[@"quelque chose de nouveau", @"new"], @[@"mets-moi de la nouvelle musique", @"new"], @[@"des chansons que je connais", @"familiar"], @[@"les tubes du moment", @"popular"], @[@"mets de la musique", @"anything"], @[@"mes titres likés", @"liked"],
                 @[@"quelque chose comme ça", @"this"], @[@"encore des chansons comme celle de Stromae", @"like celle de Stromae"], @[@"du rap sans Booba", @"rap without Booba"], @[@"tout sauf du rap", @"anything without du rap"], @[@"pas de Drake", @"without Drake"],
                 @[@"plus calme", @"more calme"], @[@"quelque chose de plus rythmé", @"more rythmé"], @[@"des chansons de Stromae", @"Stromae"], @[@"chansons d’Angèle", @"Angèle"], @[@"dans le style de Daft Punk", @"like Daft Punk"], @[@"tu peux mettre du jazz s’il te plaît", @"jazz"],
                 @[@"jazz sans paroles", @"jazz instrumental"], @[@"ajoute Hello à la file d’attente", @"queue Hello"], @[@"mets Hello ensuite", @"queue Hello"], @[@"chansons des années 80", @"chansons des années 80"],
                 @[@"Salut, mets du jazz", @"jazz"], @[@"Dessert", @"Dessert"], @[@"Sanson", @"Sanson"], @[@"Duran Duran", @"Duran Duran"], @[@"une chanson de Stromae", @"Stromae"], @[@"une chanson d'amour", @"mood amour"], @[@"une chanson que je ne connais pas", @"new"], @[@"mets Hello après", @"queue Hello"], @[@"je ne veux pas de Drake", @"without Drake"], @[@"des groupes qui ressemblent à Air", @"like Air"], @[@"quelque chose qui ressemble à Air", @"like Air"], @[@"dans le style d'Air", @"like Air"], @[@"des chansons que j'aime", @"liked"], @[@"un truc", @"anything"], @[@"des nouvelles chansons", @"new"], @[@"les plus écoutées", @"popular"], @[@"pourrais-tu mettre du jazz", @"jazz"], @[@"mets la chanson Hello", @"Hello"], @[@"un peu d'électro", @"électro"]],
        @"de": @[@[@"spiel Hello nach diesem Lied", @"queue Hello"], @[@"spiel kein Drake mehr", @"without Drake"], @[@"alles, nur kein Drake", @"anything without Drake"], @[@"ich mag kein Drake", @"without Drake"], @[@"Rock, aber kein Drake", @"Rock without Drake"], @[@"Rock aber nicht Drake", @"Rock without Drake"], @[@"den Song Du hast", @"den Song Du hast"], @[@"spiel den Song Du hast", @"Du hast"], @[@"Spiel mir das Lied vom Tod", @"das Lied vom Tod"], @[@"spiel Lass uns gehen", @"Lass uns gehen"], @[@"Musik aus den Achtzigern", @"Musik aus den Achtzigern"], @[@"etwas Neues", @"new"], @[@"spiel mal was Neues", @"new"], @[@"Musik, die ich nicht kenne", @"new"], @[@"Songs, die ich kenne", @"familiar"], @[@"die aktuellen Hits", @"popular"], @[@"was gerade beliebt ist", @"popular"], @[@"spiel Musik", @"anything"], @[@"überrasch mich", @"anything"],
                 @[@"meine Lieblingssongs", @"familiar"], @[@"meine Lieblingslieder", @"familiar"], @[@"mehr davon", @"this"], @[@"etwas wie das hier", @"this"], @[@"Hip-Hop ohne Drake", @"Hip-Hop without Drake"], @[@"alles außer Schlager", @"anything without Schlager"], @[@"kein Drake", @"without Drake"],
                 @[@"etwas Ruhigeres", @"more ruhig"], @[@"fröhlicher bitte", @"more fröhlich"], @[@"schnellere Musik", @"more schnell"], @[@"Songs von Peter Fox", @"Peter Fox"], @[@"etwas wie Radiohead", @"like Radiohead"], @[@"mach mal Jazz an", @"Jazz"], @[@"ich will Jazz hören", @"Jazz"],
                 @[@"Jazz ohne Gesang", @"Jazz instrumental"], @[@"setz Hello auf die Warteschlange", @"queue Hello"], @[@"spiel als Nächstes Hello", @"queue Hello"], @[@"Lieder zum Tanzen", @"mood Lieder zum Tanzen"], @[@"Songs aus den 80ern", @"Songs aus den 80ern"],
                 @[@"Hallo, spiel Jazz", @"Jazz"], @[@"ein Lied von Peter Fox", @"Peter Fox"], @[@"einen Song, den ich nicht kenne", @"new"], @[@"ich möchte gerne Jazz hören", @"Jazz"], @[@"kannst du mir bitte Jazz spielen", @"Jazz"], @[@"füg Hello zur Warteschlange hinzu", @"queue Hello"], @[@"füg Hello der Warteschlange hinzu", @"queue Hello"], @[@"Lieder, die ich mag", @"liked"], @[@"Sommer", @"mood Sommer"], @[@"Winter", @"mood Winter"], @[@"sowas wie Radiohead", @"like Radiohead"], @[@"mehr so was", @"this"], @[@"überrasch mich mal", @"anything"], @[@"spiel das Lied Hello", @"Hello"], @[@"ich will kein Drake", @"without Drake"]],
        @"it": @[@[@"ehi DJ, metti del jazz", @"jazz"], @[@"metti Hello dopo questa canzone", @"queue Hello"], @[@"non voglio più sentire Fedez", @"without Fedez"], @[@"metti La canzone del sole", @"La canzone del sole"], @[@"metti la canzone Dove", @"Dove"], @[@"metti Dammi tre parole", @"Dammi tre parole"], @[@"qualcosa di nuovo", @"new"], @[@"canzoni che non conosco", @"new"], @[@"le mie canzoni preferite", @"familiar"], @[@"i successi del momento", @"popular"], @[@"metti un po’ di musica", @"anything"], @[@"brani che mi piacciono", @"liked"], @[@"qualcosa di simile", @"this"],
                 @[@"altre canzoni come questa", @"this"], @[@"rap senza Fedez", @"rap without Fedez"], @[@"tutto tranne il rap", @"anything without il rap"], @[@"più tranquillo", @"more tranquillo"], @[@"qualcosa di più movimentato", @"more movimentato"], @[@"canzoni di Mina", @"Mina"],
                 @[@"qualcosa come i Coldplay", @"like i Coldplay"], @[@"metti del jazz per favore", @"jazz"], @[@"jazz senza parole", @"jazz instrumental"], @[@"aggiungi Hello alla coda", @"queue Hello"], @[@"canzoni degli anni 80", @"canzoni degli anni 80"],
                 @[@"Ciao, metti del jazz", @"jazz"], @[@"una canzone di Mina", @"Mina"], @[@"canzoni d'amore", @"mood amore"], @[@"canzoni dell'estate", @"mood estate"], @[@"qualcosa di simile ai Coldplay", @"like Coldplay"], @[@"sullo stile dei Coldplay", @"like Coldplay"], @[@"mi metti del jazz", @"jazz"], @[@"mi fai sentire Mina", @"Mina"], @[@"metti Hello dopo", @"queue Hello"], @[@"non voglio Fedez", @"without Fedez"], @[@"una canzone che non conosco", @"new"], @[@"metti la canzone Hello", @"Hello"]],
        @"ja": @[@[@"ヘイDJ、ジャズをかけて", @"ジャズ"], @[@"ジャズをかけてくれませんか", @"ジャズ"], @[@"ジャズをかけてちょうだい", @"ジャズ"], @[@"今の曲をキューに入れて", @"queue again"], @[@"何か新しい曲", @"new"], @[@"新しい曲をかけて", @"new"], @[@"知らない曲が聴きたい", @"new"], @[@"いつもの曲", @"familiar"], @[@"知っている曲を流してください", @"familiar"], @[@"人気の曲", @"popular"], @[@"何か曲をかけて", @"anything"], @[@"おまかせ", @"anything"], @[@"お気に入りの曲", @"liked"],
                 @[@"この曲みたいな曲", @"this"], @[@"もっとこういう感じの曲", @"this"], @[@"ヒップホップ、Drakeなしで", @"ヒップホップ without Drake"], @[@"Drake以外のヒップホップ", @"ヒップホップ without Drake"], @[@"ジャズ以外", @"without ジャズ"], @[@"もっと静かな曲", @"more 静か"], @[@"もう少し明るく", @"more 明るい"],
                 @[@"あいみょんの曲", @"あいみょん"], @[@"YOASOBIみたいな曲", @"like YOASOBI"], @[@"ジャズをかけて", @"ジャズ"], @[@"歌詞なしのジャズ", @"インストゥルメンタルジャズ"], @[@"Helloをキューに追加して", @"queue Hello"], @[@"次はHelloをかけて", @"queue Hello"], @[@"この曲をキューに追加", @"queue again"], @[@"90年代の邦ロック", @"90年代の邦ロック"],
                 @[@"なんかかけて", @"anything"], @[@"なんか聴きたい", @"anything"], @[@"おすすめの曲", @"anything"], @[@"次の曲", @"anything"], @[@"ジャズがいい", @"ジャズ"], @[@"ジャズを流してくれますか", @"ジャズ"], @[@"ジャズをかけてもらえますか", @"ジャズ"], @[@"ジャズが聴きたいんだけど", @"ジャズ"], @[@"いつも聴いてる曲", @"familiar"], @[@"まだ聴いたことのない曲", @"new"], @[@"ねえDJ、ジャズかけて", @"ジャズ"], @[@"夏の曲", @"mood 夏"], @[@"夏っぽい曲", @"mood 夏"], @[@"ジャズっぽい曲", @"ジャズ"]],
    };
    for (NSString *language in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSUInteger right = 0;
        for (NSArray<NSString *> *one in all[language]) {
            NSString *got = understood(one[0], @[@"en", language]);
            BOOL ok = [got isEqualToString:one[1]] || [one[1] isEqualToString:[@"anything " stringByAppendingString:got]];
            if (ok) right++;
            else printf("      \"%s\" wants %s, got %s\n", one[0].UTF8String, one[1].UTF8String, got.UTF8String);
        }
        CHECK(right == all[language].count, "%lu of %lu requests in %s are understood", (unsigned long)right, (unsigned long)all[language].count, language.UTF8String);
    }
    // Names on their own, which no language may take apart.
    NSDictionary<NSString *, NSArray<NSString *> *> *names = @{@"es": @[@"Hello", @"La Ley", @"Los Rodríguez", @"Despacito", @"Luis Miguel"], @"pt": @[@"Djavan", @"Legião Urbana", @"Os Mutantes", @"Garota de Ipanema"], @"fr": @[@"Dessert", @"Sanson", @"Daft Punk", @"Stromae", @"Édith Piaf"],
        @"de": @[@"Rammstein", @"Peter Fox", @"Die Ärzte", @"Kraftwerk", @"Nena"], @"it": @[@"Mina", @"Måneskin", @"Laura Pausini", @"Volare"], @"ja": @[@"YOASOBI", @"あいみょん", @"米津玄師", @"宇多田ヒカル"]};
    for (NSString *language in names) for (NSString *name in names[language]) {
        SGDJRequest *r = SGDJReadIn(name, @[language, @"en"]);
        CHECK([r.words isEqualToString:name] && !r.without && !r.like && !r.kind && !r.mood && !r.queue, "\"%s\" stays a name in %s", name.UTF8String, language.UTF8String);
    }
    NSArray *spanish = @[@"es-MX", @"en-US"];
    CHECK([SGDJReadIn(@"hey dj pon salsa", @[@"en", @"es"]).words isEqualToString:@"salsa"] && [SGDJReadIn(@"DJ Snake", @[@"en", @"es"]).title isEqualToString:@"DJ Snake"] && [SGDJReadIn(@"Hey Jude", @[@"es", @"en"]).words isEqualToString:@"Hey Jude"], "\"hey dj\" goes with English first too, and a name with one of them stays");
    CHECK([SGDJReadIn(@"metti Il giorno dopo", @[@"it"]).orTitle isEqualToString:@"Il giorno dopo"], "a title that ends like \"play it next\" is looked up too");
    CHECK(SGDJReadIn([@"" stringByPaddingToLength:20000 withString:@"夜に" startingAtIndex:0], @[@"ja"]).words.length <= 500, "a pasted page is read only in part");
    CHECK([SGDJReadIn(@"Sin Bandera", spanish).title isEqualToString:@"Sin Bandera"] && [SGDJReadIn(@"pon Sin Ti", spanish).title isEqualToString:@"Sin Ti"], "a name that begins like a request is looked up as one first");
    NSDictionary<NSString *, NSArray<NSString *> *> *titles = @{@"es": @[@"pon Un Verano Sin Ti", @"Un Verano Sin Ti"], @"pt": @[@"toca Menos É Mais, por favor", @"Menos É Mais"], @"fr": @[@"mets Sans Contrefaçon", @"Sans Contrefaçon"], @"de": @[@"spiel Ohne dich", @"Ohne dich"], @"it": @[@"metti Senza Fine", @"Senza Fine"]};
    for (NSString *language in titles) CHECK([SGDJReadIn(titles[language][0], @[language, @"en"]).title isEqualToString:titles[language][1]], "also after a verb in %s", language.UTF8String);
    CHECK([SGDJReadIn(@"something new", @[@"en", @"de"]).kind isEqual:@(SGDJKindNew)] && [SGDJReadIn(@"play Die for You", @[@"en", @"it"]).words isEqualToString:@"Die for You"] && SGDJReadIn(@"etwas Neues", @[@"en", @"de"]).kind, "English is read in its place among the languages");
    CHECK([SGDJReadIn(@"reggaeton sin Bad Bunny", @[@"en-US"]).words isEqualToString:@"reggaeton sin Bad Bunny"], "a language that the listener does not use is not guessed");

    SGDJFound *(^list)(NSString *) = ^(NSString *name) { SGDJFound *one = [SGDJFound new]; one.uri = [@"spotify:playlist:" stringByAppendingString:name]; one.name = name; return one; };
    SGDJHearing *(^heard)(NSString *, NSArray *, NSArray *) = ^(NSString *ask, NSArray *languages, NSArray *found) { SGDJHearing *h = [SGDJHearing new]; h.request = SGDJReadIn(ask, languages); h.found = found; return h; };
    SGDJChoice *rock = SGDJBest(heard(@"90年代の邦ロック", @[@"ja"], @[list(@"ロック名曲"), list(@"90年代 邦ロック ベスト")]), nil);
    CHECK(!rock.loose && [rock.name isEqualToString:@"90年代の邦ロック"] && [rock.sources isEqual:@[@"spotify:playlist:90年代 邦ロック ベスト"]], "a playlist fits Japanese words that have no spaces between them");
    SGDJChoice *eighties = SGDJBest(heard(@"rock de los 80", spanish, @[list(@"80s Rock"), list(@"Rock 90s")]), nil);
    CHECK(!eighties.loose && [eighties.sources isEqual:@[@"spotify:playlist:80s Rock"]], "\"los 80\" fits a playlist of the 80s");
    SGDJFound *band = [SGDJFound new];
    band.uri = @"spotify:artist:b"; band.name = @"Sin Bandera";
    CHECK(SGDJTitled(@"Sin Bandera", @[band]).heard == SGDJHeardArtist, "an artist who is called what was typed is found too");

    // What the words come to with what Spotify finds.
    SGDJFound *(^work)(NSString *, NSString *) = ^(NSString *name, NSString *artist) { SGDJFound *one = [SGDJFound new]; one.uri = [@"spotify:track:" stringByAppendingString:name]; one.name = name; one.artists = @[artist]; return one; };
    SGDJFound *(^act)(NSString *) = ^(NSString *name) { SGDJFound *one = [SGDJFound new]; one.uri = [@"spotify:artist:" stringByAppendingString:name]; one.name = name; return one; };
    for (NSArray<NSString *> *one in @[@[@"es", @"pon Un Verano Sin Ti de Bad Bunny", @"Un Verano Sin Ti", @"Bad Bunny"], @[@"pt", @"toca Não Quero Dinheiro do Tim Maia", @"Não Quero Dinheiro", @"Tim Maia"], @[@"fr", @"mets Ne me quitte pas de Jacques Brel", @"Ne me quitte pas", @"Jacques Brel"],
                                       @[@"fr", @"Non, je ne regrette rien d'Édith Piaf", @"Non, je ne regrette rien", @"Édith Piaf"], @[@"de", @"spiel Ohne dich von Rammstein", @"Ohne dich", @"Rammstein"], @[@"it", @"metti Senza una donna di Zucchero", @"Senza una donna", @"Zucchero"], @[@"ja", @"YOASOBIの夜に駆けるをかけて", @"夜に駆ける", @"YOASOBI"]]) {
        NSArray *found = @[act(one[3]), work(@"Another", one[3]), work(one[2], @"Someone Else"), work(one[2], one[3])];
        SGDJHearing *all = heard(one[1], @[one[0], @"en"], found);
        SGDJChoice *titled = (all.request.title ? SGDJTitled(all.request.title, found) : nil) ?: SGDJBest(all, nil);
        CHECK(titled.heard == SGDJHeardSong && [titled.name isEqualToString:one[2]], "a song with its artist after it is found in %s", one[0].UTF8String);
    }
    CHECK([SGDJBest(heard(@"あいみょんのマリーゴールドが聴きたい", @[@"ja"], @[act(@"あいみょん"), work(@"マリーゴールド", @"あいみょん")]), nil).name isEqualToString:@"マリーゴールド"], "and among what is found for the words");
    for (NSArray<NSString *> *one in @[@[@"es", @"canciones de Shakira y Karol G"], @[@"it", @"canzoni di Shakira e Karol G"], @[@"de", @"Songs von Shakira und Karol G"], @[@"fr", @"chansons de Shakira et Karol G"], @[@"ja", @"ShakiraとKarol Gの曲"]])
        CHECK(SGDJBest(heard(one[1], @[one[0]], @[act(@"Shakira"), act(@"Karol G")]), nil).sources.count == 2, "two artists are both played in %s", one[0].UTF8String);
    // Titles and artists that begin like a request, as VitrineDJ.x looks for them.
    SGDJChoice *(^plays)(NSString *, NSArray *, NSArray *) = ^SGDJChoice *(NSString *ask, NSArray *languages, NSArray *found) {
        SGDJHearing *h = heard(ask, languages, found);
        NSString *title = h.request.orTitle ?: h.request.title;
        SGDJChoice *titled = title ? SGDJTitled(title, found) : nil;
        return titled ?: h.request.without ? titled : h.request.queue ? SGDJBestToQueue(h) : SGDJBest(h, nil);
    };
    for (NSArray<NSString *> *one in @[@[@"A Thousand Miles", @"Vanessa Carlton"], @[@"A Sky Full of Stars", @"Coldplay"], @[@"Some Nights", @"fun."], @[@"More Than a Feeling", @"Boston"], @[@"Not Like Us", @"Kendrick Lamar"], @[@"Without Me", @"Eminem"], @[@"No Scrubs", @"TLC"], @[@"Like a Prayer", @"Madonna"],
                                       @[@"Let's Dance", @"David Bowie"], @[@"Start Me Up", @"The Rolling Stones"], @[@"Right Now", @"Van Halen"], @[@"Play That Funky Music", @"Wild Cherry"], @[@"Play No Games", @"Big Sean"], @[@"Hear Me Now", @"Alok"], @[@"Put On a Happy Face", @"Tony Bennett"], @[@"Hello", @"Adele"]]) {
        NSArray *found = @[list([one[0] stringByAppendingString:@" Radio Hits"]), act(@"Somebody"), work(one[0], one[1])];
        NSMutableArray *missed = [NSMutableArray array];
        for (NSString *form in @[@"%@", @"play %@", @"queue %@", @"please play %@", @"play %@ please", @"%@ by @", @"play %@ by @"]) {
            NSString *ask = [[form stringByReplacingOccurrencesOfString:@"%@" withString:one[0]] stringByReplacingOccurrencesOfString:@"@" withString:one[1]];
            if (![plays(ask, @[@"en"], found).name isEqualToString:one[0]]) [missed addObject:ask];
        }
        CHECK(!missed.count, "\"%s\" is found by its title (%s)", one[0].UTF8String, [missed componentsJoinedByString:@", "].UTF8String);
    }
    for (NSString *ask in @[@"No Doubt", @"play No Doubt", @"songs by No Doubt", @"play something by No Doubt", @"some music by No Doubt", @"songs like No Doubt"])
        CHECK([plays(ask, @[@"en"], @[act(@"Doubt"), act(@"No Doubt")]).name isEqualToString:@"No Doubt"], "\"%s\" is about the artist", ask.UTF8String);
    for (NSString *ask in @[@"no Drake", @"play no Drake", @"hip hop but no Drake", @"songs by Rihanna without Drake", @"songs like Rihanna but no Drake"])
        CHECK([SGDJRead(ask).without isEqualToString:@"Drake"], "\"%s\" leaves Drake out", ask.UTF8String);
    for (NSString *ask in @[@"play some rap songs", @"play a love song", @"I want to hear a love song", @"put on some jazz", @"a party song", @"play a Christmas carol"]) {
        NSString *name = @{@"play some rap songs": @"Some Rap Songs", @"put on some jazz": @"Some Jazz", @"a party song": @"A Party Song", @"play a Christmas carol": @"A Christmas Carol"}[ask] ?: @"A Love Song";
        CHECK(plays(ask, @[@"en"], @[work(name, @"Somebody"), list(@"Rap Love Jazz Party Christmas Carol")]).heard == SGDJHeardPlaylists, "\"%s\" is a mood or genre, also with a song called so", ask.UTF8String);
    }
    for (NSString *ask in @[@"put on Weezer", @"listen to Weezer", @"play Weezer", @"I want to hear Weezer"])
        CHECK(plays(ask, @[@"en"], @[act(@"Weezer"), work(@"Weezer", @"Weezer")]).heard == SGDJHeardArtist, "\"%s\" is the artist and not the album called so", ask.UTF8String);
    for (NSString *ask in @[@"I want to hear Not Like Us", @"can you put on Not Like Us", @"put on Not Like Us please"])
        CHECK([plays(ask, @[@"en"], @[work(@"Not Like Us", @"Somebody")]).name isEqualToString:@"Not Like Us"], "\"%s\" finds the title", ask.UTF8String);
    CHECK([plays(@"put on Start Me Up", @[@"en"], @[work(@"Start Me Up", @"Somebody")]).name isEqualToString:@"Start Me Up"] && [plays(@"Metti una sera a cena", @[@"it"], @[work(@"Metti una sera a cena", @"Somebody")]).name length] && [plays(@"toca Ai Se Eu Te Pego", @[@"pt"], @[work(@"Ai Se Eu Te Pego", @"Somebody")]).name length], "a title keeps a verb of its own");
    CHECK([plays(@"play jazz", @[@"en"], @[work(@"Jazz", @"Somebody"), list(@"Jazz Classics")]).sources isEqual:@[@"spotify:playlist:Jazz Classics"]], "a mood after \"play\" stays one");
    for (NSArray<NSString *> *one in @[@[@"es", @"canciones de Sin Bandera", @"Sin Bandera"], @[@"es", @"pon algo de Nada Surf", @"Nada Surf"], @[@"pt", @"músicas do Sem Limites", @"Sem Limites"], @[@"fr", @"chansons de Sans Pression", @"Sans Pression"], @[@"de", @"Songs von Ohne Alles", @"Ohne Alles"], @[@"it", @"canzoni dei Senza Nome", @"Senza Nome"], @[@"ja", @"なしの曲をかけて", @"なし"],
                                       @[@"es", @"pon Algo Contigo", @"Algo Contigo"], @[@"es", @"pon Más Que Nada", @"Más Que Nada"], @[@"es", @"Una Lady Como Tú", @"Una Lady Como Tú"], @[@"pt", @"toca Mais Uma Vez", @"Mais Uma Vez"], @[@"fr", @"mets Comme d'habitude", @"Comme d'habitude"], @[@"fr", @"mets Un peu plus près des étoiles", @"Un peu plus près des étoiles"], @[@"de", @"spiel Wie schön du bist", @"Wie schön du bist"], @[@"de", @"spiel Ein Kompliment", @"Ein Kompliment"], @[@"it", @"metti Una vita in vacanza", @"Una vita in vacanza"], @[@"it", @"metti Come mai", @"Come mai"], @[@"ja", @"もっと強くをかけて", @"もっと強く"]])
        CHECK([plays(one[1], @[one[0], @"en"], @[act(@"Somebody"), act(one[2]), work(one[2], @"Somebody")]).name isEqualToString:one[2]], "\"%s\" is a name", one[1].UTF8String);
    CHECK([SGDJReadIn(@"Djavan, por favor", @[@"pt"]).words isEqualToString:@"Djavan"] && [SGDJReadIn(@"Oi Djavan", @[@"pt", @"en"]).words hasSuffix:@"Djavan"] && [SGDJReadIn(@"Hey Django", @[@"en"]).words isEqualToString:@"Hey Django"], "a name that begins with \"dj\" is whole");
    for (NSArray<NSString *> *one in @[@[@"Eazy E and Ice Cube", @"Eazy-E", @"Ice Cube"], @[@"Rodrigo y Gabriela and Gipsy Kings", @"Rodrigo y Gabriela", @"Gipsy Kings"]])
        CHECK(SGDJBest(heard(one[0], @[@"en"], @[act(one[1]), act(one[2])]), nil).sources.count == 2, "\"%s\" is two artists", one[0].UTF8String);
    CHECK([SGDJTitled(SGDJReadIn(@"Ohne dich Rammstein", @[@"de"]).title, @[act(@"Rammstein"), work(@"Ohne dich", @"Rammstein")]).name isEqualToString:@"Ohne dich"], "a song's artist can come right after its title");
    CHECK([SGDJReadIn(@"Quiero Bailar", spanish).title isEqualToString:@"Quiero Bailar"] && [SGDJReadIn(@"藤井風の曲をかけて", @[@"ja"]).words isEqualToString:@"藤井風"], "a title of a verb and a mood, and an artist who ends like \"in the style of\"");
    CHECK([SGDJBest(heard(@"50s music", @[@"en"], @[list(@"Top 50 - Global"), list(@"50s Hits")]), nil).sources isEqual:@[@"spotify:playlist:50s Hits"]] && [SGDJBest(heard(@"música dos anos 80", @[@"pt"], @[list(@"80s Hits")]), nil).name length] && !SGDJBest(heard(@"música dos anos 80", @[@"pt"], @[list(@"80s Hits")]), nil).loose, "\"top 50\" is no decade, \"anos 80\" is");
    CHECK([SGDJBest(heard(@"春の曲", @[@"ja"], @[list(@"青春ソング"), list(@"春うた")]), nil).sources isEqual:@[@"spotify:playlist:春うた"]], "nor is one kanji found inside a longer word");
    CHECK([SGDJArtistNamed(@"los Beatles", @[act(@"The Beatles")]).name isEqualToString:@"The Beatles"] && [SGDJArtistNamed(@"Los Rodríguez", @[act(@"Rodríguez"), act(@"Los Rodríguez")]).name isEqualToString:@"Los Rodríguez"], "an article of the language is no part of a name, but for a name that has it");
    CHECK([SGDJBest(heard(@"明るい曲", @[@"ja"], @[list(@"明日への応援曲"), list(@"明るい気分")]), nil).sources isEqual:@[@"spotify:playlist:明るい気分"]] && !SGDJBest(heard(@"夏の曲", @[@"ja"], @[list(@"夏ソング")]), nil).loose, "one kanji is not enough for a playlist to fit");
    return sFailed;
}
