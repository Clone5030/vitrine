// How a request is put in languages other than English, for SGDJReadIn (SGDJRequest.h). Only the words around the music
// are here: the artist, the genre or the mood stays as the listener wrote it, and Spotify's search takes it so.
//
// Another language is one more table in tables(). Its patterns are matched without accents (unless `accents` says that they
// matter) and without case, against the whole of the text, and what a group holds is taken from the text as it was
// written:
//   strip    talk around the request, which is what the group holds: first what comes before a verb such as "play", then
//            the verbs, and last what comes after all
//   queue    after what plays, the group is what to queue
//   without  the first group is the music, or nothing, and the second one what to leave out
//   except   the same with the groups the other way round
//   any      nothing in particular
//   fresh, known, hits, liked   the DJ's own kinds and Liked Songs
//   this     like the song that plays
//   song     the song that plays itself, which only goes in the queue
//   like, by, some   songs like, by or of what the group holds
//   more     more of a mood: the group is one of `moods`, or one of `degrees`, which has the mood for it
//   genres   music like one of these is that music, and no artist's
//   moods    alone, these words mean the mood and not a song called so. `bland` words between them say nothing
//   sung     songs without singing, anywhere in the text. It becomes `instrumental`, or that English word
#import "SGDJRequest.h"

static NSDictionary<NSString *, NSDictionary *> *tables(void) {
    static NSDictionary *tables;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tables = @{
        @"es": @{
            @"strip": @[@"(?:oye|por favor|puedes|podrias|me puedes|quiero|quisiera|me gustaria|me apetece|tengo ganas de|vamos a),? (.+)",
                        @"(?:(?:me )?pon(?:me|nos|er|erme|es)?|reproduce|reproducir|toca(?:me|r)?|dame|escuchar|oir)(?: ahora)?(?: (?-i:a)| (?:la cancion|el tema|el album|el disco)(?! del? ))? (.+)", @"(.+?),? (?:por favor|ahora|sin parar)"],
            @"queue": @[@"(?:pon|anade|agrega|mete|encola) (.+?) (?:a|en) (?:la |mi )?(?:cola|fila)", @"(?:pon|anade|agrega|mete) (?:a|en) (?:la |mi )?(?:cola|fila) (.+)", @"encola (.+)",
                        @"(?:pon|reproduce|toca) (.+?)(?<! hasta) (?:a continuacion|luego|despues(?: de est[ae](?: cancion| tema)?)?)", @"(?:pon|reproduce|toca) a continuacion (.+)"],
            @"without": @"(?:(.*?)(?<! del?)(?<! de los)(?<! como),? )?(?:pero |y |con )?(?:sin|menos|excepto|salvo|nada de|no (?:quiero|me gusta|(?:me )?pongas)(?: escuchar| oir)?(?: (?-i:a))?)(?: mas)?(?: (?:canciones|musica|nada) de)? (.+)",
            @"any": @"(?:algo|cualquier cosa|lo que (?:sea|quieras)|sorprendeme|musica|(?:algo de|un poco de|mas|otra) musica|canciones|(?:una|otra) cancion|todo|elige tu|tu eliges)",
            @"fresh": @"(?:(?:algo|musica|canciones|una cancion|un tema|cosas|artistas) (?:nuev[oa]s?|diferentes?|distint[oa]s?|que no (?:conozca|conozco|haya escuchado|he escuchado))|novedades|descubrir (?:algo|musica)(?: nuev[oa])?)",
            @"known": @"(?:(?:algo|musica|canciones)(?: que)? (?:conocid[oa]s?|familiar(?:es)?|(?:ya )?(?:conozco|conozca))|mi musica|mis canciones|mis (?:canciones )?(?:favorit[oa]s|preferid[oa]s)|lo de siempre)",
            @"hits": @"(?:(?:los )?(?:grandes )?exitos(?: (?:actuales|de (?:hoy|ahora)|del momento))?|lo mas (?:popular|escuchado|sonado)|(?:algo|musica|canciones) popular(?:es)?|(?:que|lo que) (?:esta de moda|se escucha ahora)|(?:algo|musica) de moda)",
            @"liked": @"(?:las |mis )?(?:canciones|temas) (?:que me (?:gustan|gustaron)|guardad[oa]s)|mis me gusta",
            @"this": @"(?:(?:algo|musica|canciones|mas) )*(?:(?:como|del estilo de) (?:est[oae]|esta cancion|este tema)|asi|(?:parecid|similar)(?:[oa]s?|es)?(?: a (?:est[oae]|esta cancion|este tema))?)",
            @"song": @"est[aeo](?: (?:cancion|tema))?",
            @"like": @"(?:(?:algo|musica|canciones|artistas|grupos|cosas|mas) )*(?:como|(?:parecid[oa]s?|similar(?:es)?) a|(?:al|del) estilo de|(?:que suene|que suenen) (?:como|a)) (.+)",
            @"by": @"(?:(?:las|unas|una|un|otra|los|mas|algunas) )?(?:mejores )?(?:canciones|cancion|musica|temas?|exitos|cosas|algo) de(?: (?-i:la|los|las))? (.+)",
            @"some": @"(?:algo de|un poco de|mas|unas?|unos) (.+)",
            @"more": @"(?:(?:algo|musica|canciones|un poco|mucho) )*mas (.+)",
            @"moods": @"alegre alegres feliz felices triste tristes tranquilo tranquila tranquilas relajado relajada relajante lento lenta lentas rapido rapida rapidas movido movida movidas animado animada animadas energico energica "
                      @"suave suaves fuerte oscuro oscura romantico romantica bailable bailables calmado calmada ruidoso intenso intensa fiesta estudiar dormir correr entrenar trabajar cocinar bailar conducir relajarme concentrarme noche manana verano invierno lluvia navidad amor",
            @"bland": @"musica canciones algo para de la el por y una un con",
            @"sung": @"sin (?:letras?|voz|voces|palabras|cantantes?)",
        },
        @"pt": @{
            @"strip": @[@"(?:ei|oi|por favor|voce pode|pode|poderia|da pra|eu quero|quero|queria|eu gostaria de|gostaria de|vamos),? (.+)",
                        @"(?:me )?(?:toca(?:r)?|toque|coloca(?:r)?|coloque|bota(?:r)?|bote|poe|reproduz(?:ir|a)?|ouvir|escutar)(?: ai(?! se )| pra mim| para mim| agora)?(?: (?:a musica|o album|o disco)(?! d[aeo]s? )| (?-i:o|a|os|as)(?! que | de ))? (.+)", @"(.+?),? (?:por favor|agora|sem parar)"],
            @"queue": @[@"(?:coloca|coloque|bota|bote|poe|adiciona|adicione) (.+?) (?:na|a) (?:minha )?fila", @"(?:coloca|coloque|bota|bote|poe|adiciona|adicione) (?:na|a) (?:minha )?fila (.+)",
                        @"(?:toca|toque|coloca|coloque) (.+?) (?:em seguida|a seguir|depois(?: dess[ae](?: musica)?)?)", @"(?:toca|toque|coloca|coloque) (?:em seguida|a seguir) (.+)"],
            @"without": @"(?:(.*?)(?<! d[eoa]s?)(?<! como),? )?(?:mas |e |com )?(?:sem|menos|exceto|tirando|nada de|nao (?:quero|toca|toque|coloca|coloque)(?: mais)?(?: ouvir| escutar)?)(?: mais)?(?: (?:musicas?|nada) (?:de|do|da))? (?:o |a )?(.+)",
            @"any": @"(?:algo|alguma coisa|qualquer (?:coisa|uma)|me surpreend[ae]|surpreenda me|musicas?|(?:uma|mais|outra|alguma) musica|(?:um pouco de) musica|tudo|voce (?:escolhe|decide)|tanto faz)",
            @"fresh": @"(?:(?:algo|alguma coisa|coisas?|(?:uma )?musicas?|artistas) (?:nov[oa]s?|diferentes?|que (?:eu )?(?:nao conheco|nao conheca|nunca ouvi))|novidades|lancamentos|descobrir (?:algo|musicas?)(?: nov[oa]s?)?)",
            @"known": @"(?:(?:algo|musicas?)(?: que)? (?:conhecid[oa]s?|familiar(?:es)?|(?:eu )?(?:ja )?conheco)|minhas? musicas?|(?:as )?minhas(?: musicas)? (?:favoritas|preferidas)|o de sempre)",
            @"hits": @"(?:(?:os )?(?:maiores )?(?:sucessos|hits)(?: (?:atuais|de hoje|do momento))?|(?:as )?(?:musicas )?mais (?:tocadas|ouvidas|populares)|(?:algo|musicas?) popular(?:es)?|o que (?:esta|ta) (?:em alta|bombando|na moda)|em alta)",
            @"liked": @"(?:as |minhas )?musicas (?:curtidas|salvas|que (?:eu )?(?:curti|curto|gosto))|minhas curtidas",
            @"this": @"(?:(?:algo|mais|musicas?|coisas?) )*(?:(?:como|tipo|igual a?|no estilo d) ?(?:ess[ae]|est[ae]|isso|isto|dess[ae]|dest[ae])(?: musica)?|assim|parecid[oa]s?(?: com (?:ess[ae]|est[ae]|isso)(?: musica)?)?)",
            @"song": @"(?:ess|est)[ae](?: musica)?",
            @"like": @"(?:(?:algo|musicas?|artistas|bandas|coisas?|mais) )*(?:como|tipo|(?:parecid[oa]s?) com|similar(?:es)? a|no estilo d[eoa]) (.+)",
            @"by": @"(?:(?:as|umas|uma|outra|os|mais|algumas) )?(?:melhores )?(?:musicas?|cancoes|cancao|sucessos|hits|coisas|algo|uma) d(?:e|o|a|os|as) (.+)",
            @"some": @"(?:um pouco de|algo de|mais|umas?|uns) (.+)",
            @"more": @"(?:(?:algo|musicas?|alguma coisa|um pouco|bem|muito) )*mais (.+)",
            @"moods": @"alegre alegres feliz felizes triste tristes calmo calma calmas tranquilo tranquila tranquilas relaxante relaxantes lento lenta lentas rapido rapida rapidas agitado agitada agitadas animado animada animadas energetico "
                      @"suave suaves pesado pesada romantico romantica romanticas dancante dancantes intenso intensa festa estudar dormir correr treinar malhar trabalhar cozinhar dancar dirigir relaxar noite manha verao inverno chuva natal amor",
            @"bland": @"musica musicas algo para pra de da do o a e um uma com",
            @"sung": @"sem (?:letras?|voz|vozes|vocais|vocal|palavras)",
        },
        @"fr": @{
            @"strip": @[@"(?:he(?=[, ])|s'il te plait|stp|tu peux|peux[ -]tu|est-ce que tu peux|tu pourrais|pourrais[ -]tu|pouvez[ -]vous|vous pouvez|je veux|je voudrais|j'aimerais|j'ai envie d(?:e |')|on veut),? ?(.+)",
                        @"(?:me |nous )?(?:mets?(?:[ -]moi|[ -]nous)?|mettre|joue(?:[ -]moi)?|jouer|passe(?:[ -]moi)?|passer|lance|lancer|ecouter|entendre|d'ecouter|donne[ -]moi)(?: maintenant)?(?: (?:la chanson|le morceau|le titre|l'album)(?! des? | du | d'))? (.+)",
                        @"(.+?),? (?:s'il te plait|s'il vous plait|stp|svp|maintenant)"],
            @"queue": @[@"(?:mets|ajoute|rajoute) (.+?) (?:a|dans|en) (?:la |ma )?(?:file(?: d'attente)?|liste d'attente)", @"(?:mets|ajoute|rajoute) (?:a|dans|en) (?:la |ma )?(?:file(?: d'attente)?|liste d'attente) (.+)",
                        @"(?:mets|joue|passe) (.+?) (?:ensuite|(?:juste )?apres(?: (?:celle-ci|celui-ci|cette chanson|ce titre|ce morceau|ca))?)", @"(?:mets|joue|passe) ensuite (.+)"],
            @"without": @"(?:(.*?)(?<! des?)(?<! du)(?<! comme)(?<! veux)(?<! mets)(?<! joue),? )?(?:mais |et |avec )?(?:(?:sans|sauf|excepte|a part) |moins d(?:e |')|(?:(?<=^)|(?<=, )|(?<=mais )|(?<=et ))(?:surtout )?(?:pas|rien) d(?:e |')|(?:je ne veux|ne mets|ne joue) (?:pas|plus) (?:ecouter |entendre )?(?:de |d')?)(?:(?:chansons|musique|morceaux) (?:de |d'))?(.+)",
            @"any": @"(?:quelque chose|un truc|n'importe quoi|ce que tu veux|surprends[ -]moi|(?:de la |encore de la |une autre )?musique|(?:une|une autre) chanson|des chansons|tout|a toi de choisir|tu choisis|peu importe)",
            @"fresh": @"(?:quelque chose de (?:nouveau|neuf|different)|(?:du|de) (?:nouveau|neuf)|(?:de la |des? )?(?:nouvelles?|nouveaux|nouveautes?)(?: (?:musiques?|chansons|morceaux|titres|artistes|sorties))?|des nouveautes|(?:quelque chose|un truc|une chanson|(?:de la )?musique|(?:des )?(?:chansons|morceaux|titres)) que je (?:ne )?connais pas|(?:me faire )?decouvrir (?:de la (?:nouvelle )?musique|quelque chose))",
            @"known": @"(?:quelque chose de (?:connu|familier)|(?:quelque chose|(?:de la )?musique|(?:des |les )?(?:chansons|morceaux|titres)) que je connais(?: deja)?|ma musique|mes (?:chansons|morceaux|titres)(?: prefere(?:e?)s)?|mes prefere(?:e?)s|mes favoris)",
            @"hits": @"(?:(?:les |des )?(?:grands |plus grands )?(?:tubes|hits)(?: (?:du moment|actuels|d'aujourd'hui))?|ce qui (?:marche|est populaire|est a la mode|cartonne)(?: en ce moment)?|(?:quelque chose de|(?:de la )?musique|(?:des )?(?:chansons|titres)) populaires?|(?:les )?tendances?|les (?:(?:chansons|morceaux|titres) les )?plus (?:ecoute(?:e?)s|populaires))",
            @"liked": @"(?:mes |les |des )?(?:titres|chansons|morceaux) (?:que j'aime(?: bien)?|likes|likees|aimes|aimees|que j'ai (?:aime|like)(?:e?s)?)|mes likes",
            @"this": @"(?:(?:quelque chose|encore|(?:de la )?musique|(?:des )?(?:chansons|morceaux)|plus)(?: de)? )*(?:comme (?:ca|cela|ceci|cette chanson|ce morceau|ce titre)|dans (?:ce|le meme) (?:style|genre|esprit)|(?:similaires?|semblables?)(?: a (?:ca|cette chanson|ce morceau))?)",
            @"song": @"(?:cette chanson|ce (?:morceau|titre)|ca)",
            @"like": @"(?:(?:quelque chose|(?:de la )?musique|(?:des )?(?:chansons|morceaux|artistes|groupes|trucs?)|encore|du)(?: de)? )*(?:(?:comme(?: du| de la)?|qui ressemble(?:nt)? a|(?:similaires?|semblables?) a|dans le (?:style|genre) d(?:e|u)|(?:facon|style)) |dans le (?:style|genre) d')(.+)",
            @"by": @"(?:(?:les|des|une|un|une autre|quelques|plus de|de la) )?(?:meilleur(?:e?)s )?(?:chansons?|musiques?|morceaux?|titres?|tubes|hits|trucs) (?:des? |du |d'(?=\\S))(?!annees )(.+)",
            @"some": @"(?:(?:un peu de|du|de la|encore du|encore de la|plus de|des) |un peu d'|de l')(.+)",
            @"more": @"(?:(?:quelque chose|(?:de la )?musique|(?:des )?(?:chansons|morceaux)|un peu|beaucoup)(?: de)? )*plus (.+)",
            @"moods": @"joyeux joyeuse gai gaie heureux triste tristes calme calmes tranquille doux douce lent lente lents rapide rapides rythme rythmee entrainant entrainante energique dynamique dansant dansante festif festive sombre fort forte intense "
                      @"romantique relaxant relaxante detente fete etudier travailler dormir courir cuisiner danser conduire bosser reviser soir nuit matin ete hiver pluie noel amour",
            @"bland": @"musique musiques chanson chansons quelque chose pour de la le les du des l d et une un avec",
            @"sung": @"sans (?:paroles?|voix|chant|chanteurs?)",
        },
        @"de": @{
            @"strip": @[@"(?:he|bitte|kannst du|konntest du|ich will|ich mochte(?: gerne?)?|ich wurde gern(?:e)?|ich hatte gern(?:e)?|ich habe lust auf|lass uns),? (?:bitte |mal |mir |uns )*(.+)",
                        @"(?:mach|leg) (?:mir |uns |mal |bitte )*(.+?) (?:an|auf|rein)", @"(?:spiel(?:e)?|gib) (?:mir |uns |mal |bitte |jetzt )*(?:(?:das lied|den song|den titel|das album) (?!(?:vom?|de[rsnm]|aus|zum) ))?(.+?)(?: ab)?", @"(.+?) (?:horen|anhoren|spielen|abspielen|anmachen|auflegen)",
                        @"(.+?),? (?:bitte|jetzt)"],
            @"queue": @[@"(?:setz(?:e)?|pack(?:e)?|tu|fug(?:e)?|stell(?:e)?|leg(?:e)?) (.+?) (?:(?:in|auf|an|zu)(?: die| der| meine| meiner)?|zur|der) (?:warteschlange|schlange|queue)(?: hinzu)?", @"spiel(?:e)? (?:als nachstes|danach) (.+)",
                        @"spiel(?:e)? (.+?) (?:als nachstes|danach|nach (?:diesem|dem) (?:lied|song))"],
            @"without": @"(?:(.*?)(?<! vo[nm])(?<! wie)(?<!ich mag),? )?(?:aber |und |mit |nur |blo(?:ß|ss) |ich mag )?(?:ohne|au(?:ß|ss)er|bis auf|nur nicht|weniger|(?:(?<=^)|(?<=, )|(?<=aber )|(?<=und )|(?<=nur )|(?<=blo[ßs] )|(?<=bloss )|(?<=ich mag ))(?:nicht|kein(?:e|en|er)?))(?: mehr)?(?: (?:songs|lieder|musik|titel) von)? (.+?)(?: mehr)?",
            @"any": @"(?:(?:irgend)?(?:et)?was|egal(?: was)?|uberrasch(?:e)? mich(?: mal)?|musik|(?:et)?was musik|(?:mehr|andere) musik|lieder|songs|(?:ein|irgendein) (?:lied|song)|alles|such du aus|du entscheidest)",
            @"fresh": @"(?:(?:(?:et)?was|irgendwas) (?:neues|anderes|frisches|unbekanntes)|(?:neue|unbekannte|frische) (?:musik|songs|lieder|titel|kunstler)|neues|neuheiten|neuerscheinungen|(?:(?:et)?was|songs|lieder|musik|ein lied|einen song),?(?: das| den| die| was)? ich (?:noch )?nicht kenne|(?:neue )?musik entdecken)",
            @"known": @"(?:(?:et)?was (?:bekanntes|vertrautes)|(?:bekannte|vertraute) (?:musik|songs|lieder)|(?:et)?(?:was|songs|lieder|musik),?(?: das| die| was)? ich (?:schon )?kenne|meine (?:musik|songs|lieder|lieblingsmusik|lieblingslieder|lieblingssongs|favoriten)|das ubliche)",
            @"hits": @"(?:(?:die )?(?:aktuellen? |gro(?:ß|ss)ten )?(?:hits|charts)(?: von heute)?|(?:die )?beliebte(?:n|ste|sten)? (?:musik|songs|lieder)|was (?:gerade |ist )*(?:beliebt|angesagt|in)(?: ist)?|(?:et)?was (?:beliebtes|angesagtes))",
            @"liked": @"(?:meine )?(?:gelikte[nr]? (?:songs|lieder|titel)|gespeicherte[nr]? (?:songs|lieder|titel)|likes|(?:songs|lieder|musik|titel),? (?:die (?:ich mag|mir gefallen|mir gefallt)))",
            @"this": @"(?:(?:mehr|(?:et)?was|noch|musik|songs|lieder) )*(?:(?:so )?wie (?:das|dies(?:es|er|e)?|dieses lied|dieser song)(?: hier)?|in (?:der|dieser) (?:art|richtung)|(?:so )?(?:ahnliche(?:s|r)?)(?: (?:musik|songs|lieder))?|so ?was|davon)",
            @"song": @"(?:das|dies(?:es|en|er)|(?:diese[sn]|das|den) (?:lied|song|titel))",
            @"like": @"(?:(?:mehr|so ?was|(?:et)?was|musik|songs|lieder|kunstler|bands|ahnliche(?:s|r)?) )*(?:(?:so |ahnlich )?wie|im stil von|in der art von) (.+)",
            @"by": @"(?:(?:die|mehr|ein paar|einige|ein|einen) )?(?:besten )?(?:songs?|lied(?:er)?|musik|titel|hits|(?:et)?was) (?:von|vom|aus den|aus der|aus) (.+)",
            @"some": @"(?:ein bisschen|ein wenig|etwas|bisschen|ein paar|noch mehr|mehr|einen?|eine) (.+)",
            @"more": @"(?:(?:bitte|(?:et)?was|musik|noch|viel|mehr|ein bisschen|ein wenig|es) )*(\\S+?er)(?:e|es|en)?(?: (?:musik|songs|lieder|titel))?",
            @"degrees": @{@"ruhiger": @"ruhig", @"langsamer": @"langsam", @"schneller": @"schnell", @"frohlicher": @"fröhlich", @"trauriger": @"traurig", @"lauter": @"laut", @"leiser": @"ruhig", @"harter": @"hart", @"dunkler": @"dunkel", @"dusterer": @"düster",
                          @"entspannter": @"entspannt", @"energischer": @"energiegeladen", @"lebhafter": @"lebhaft", @"sanfter": @"sanft", @"heiterer": @"heiter", @"romantischer": @"romantisch", @"melancholischer": @"melancholisch", @"tanzbarer": @"tanzbar", @"rockiger": @"rockig", @"neuer": @"neu"},
            @"moods": @"frohlich frohliche frohliches traurig traurige trauriges ruhig ruhige ruhiges entspannt entspannte entspanntes langsam langsame langsames schnell schnelle schnelles laut laute energiegeladen lebhaft sanft sanfte dunkel duster heiter "
                      @"romantisch romantische melancholisch tanzbar rockig gute laune party tanzen lernen schlafen einschlafen arbeiten kochen laufen joggen entspannen konzentrieren autofahren training sport abend nacht morgen sommer winter regen weihnachten liebe",
            @"bland": @"musik lieder songs etwas was fur zum zur den die das der beim und mit ein eine",
            @"sung": @"ohne (?:text|texte|gesang|worte|stimmen?)",
        },
        @"it": @{
            @"strip": @[@"(?:ehi|per favore|puoi|potresti|mi puoi|voglio|vorrei|mi piacerebbe|ho voglia di|mi va),? (.+)",
                        @"(?:(?:mi )?metti(?:mi|ci)?|mettere|metter[em]i|mi fai (?:sentire|ascoltare)|riproduci|riprodurre|suona(?:mi)?|suonare|fammi (?:sentire|ascoltare)|dammi|ascoltare|sentire)(?: ora| adesso)?(?: (?:la canzone|il brano|l'album)(?! d(?:i|el|ei|egli|ella|elle|ello) | dell'))? (.+)", @"(.+?),? (?:per favore|per piacere|adesso)"],
            @"queue": @[@"(?:metti|aggiungi) (.+?) (?:in|alla|nella) (?:mia )?coda", @"(?:metti|aggiungi) (?:in|alla|nella) (?:mia )?coda (.+)", @"(?:metti|riproduci|suona) (.+?) (?:subito )?dopo(?: quest[ao](?: canzone| brano)?)?"],
            @"without": @"(?:(.*?)(?<! d(?:i|ei|el))(?<! d(?:egli|ella|elle))(?<! come),? )?(?:ma |e |con )?(?:senza|tranne|eccetto|a parte|meno|niente|non (?:voglio|mettere)(?: piu)?(?: (?:sentire|ascoltare))?)(?: piu)?(?: (?:canzoni|musica|brani) d(?:i|ei|egli|elle|ella|el))? (.+)",
            @"any": @"(?:qualcosa|qualsiasi cosa|quello che vuoi|sorprendimi|(?:della |un po' di |altra )?musica|(?:una |un'altra )?canzone|canzoni|tutto|scegli tu|fai tu)",
            @"fresh": @"(?:qualcosa (?:di (?:nuovo|diverso)|che non (?:conosco|ho mai sentito))|(?:nuova musica|musica nuova|nuove canzoni|canzoni nuove|nuovi artisti)|novita|nuove uscite|(?:musica|(?:una )?canzone|canzoni|(?:un )?brano|brani) che non conosco|scoprire (?:qualcosa(?: di nuovo)?|(?:nuova )?musica(?: nuova)?))",
            @"known": @"(?:qualcosa (?:di (?:conosciuto|familiare)|che (?:conosco|so gia))|(?:musica|(?:le )?canzoni|brani) che (?:gia )?conosco|la mia musica|le mie canzoni(?: preferite)?|i miei (?:brani )?preferiti|le mie preferite|il solito)",
            @"hits": @"(?:(?:i |le )?(?:piu grandi )?(?:successi|hit)(?: (?:del momento|di oggi|attuali))?|(?:le (?:canzoni )?)?piu ascoltate|(?:qualcosa di|musica|canzoni) popolar[ei]|(?:quello|cosa) (?:che )?va di moda|(?:le )?tendenze)",
            @"liked": @"(?:i |le )?(?:brani|canzoni) che (?:mi piacciono|ho salvato)|(?:i miei )?(?:brani|canzoni) (?:salvat[ie]|preferit[ie] salvat[ie])|i miei mi piace",
            @"this": @"(?:(?:qualcosa|altra|altre|altro|musica|canzoni|brani|piu)(?: di)? )*(?:come (?:quest[aoe]|questa canzone|questo brano)|cosi|del genere|simil[ei](?: a quest[ao](?: canzone| brano)?)?)",
            @"song": @"(?:quest[ao](?: (?:canzone|brano))?)",
            @"like": @"(?:(?:qualcosa|musica|canzoni|brani|artisti|gruppi|altro)(?: di)? )*(?:(?:come|alla)|simil[ei] a(?:i|gli|l|lla|lle)?|(?:in|nello|sullo) stile(?: d(?:i|ei|egli|el|ella|elle))?) (.+)",
            @"by": @"(?:(?:le|delle|i|dei|altre|alcune|una|un|un'altra|un altro) )?(?:migliori )?(?:canzon[ei]|musica|bran[oi]|successi|hit|pezz[oi]|qualcosa) (?:d(?:i|ei|egli|elle|ella|el) |d(?:ell)?')(.+)",
            @"some": @"(?:un po' di|un po di|altro|altra|del|della|dello|dei|delle|una?) (.+)",
            @"more": @"(?:(?:qualcosa|musica|canzoni|un po'?|molto)(?: di)? )*piu (.+)",
            @"moods": @"allegro allegra allegre felice felici triste tristi tranquillo tranquilla tranquille calmo calma rilassante rilassanti lento lenta lente veloce veloci movimentato movimentata energico energica ritmato ritmata ballabile ballabili dolce dolci "
                      @"cupo cupa forte intenso intensa romantico romantica romantiche festa studiare dormire correre allenarmi lavorare cucinare ballare guidare rilassarmi concentrarmi sera notte mattina estate inverno pioggia natale amore",
            @"bland": @"musica canzoni brani qualcosa per di da la il le lo i gli e un una con",
            @"sung": @"senza (?:parole|testo|voce|voci|cantato)",
        },
        @"ja": @{
            @"accents": @YES,   // カ and ガ are two letters
            @"strip": @[@"(?:ねえ|ねぇ|ディージェイ)[、, 　]*(?:DJ[、, 　]*)?(.+)", @"(.+?)[をが]?(?:かけて|流して|ながして|再生して|聴かせて|聞かせて|きかせて|聴きたい|聞きたい|ききたい|お願い|おねがい)(?:ください|下さい|ほしい|欲しい|くれる|くれない|くれます|くれません|もらえる|もらえます|もらえません|ちょうだい|頂戴|します|んだけど|んですけど|んです|です|か|な|ね|よ)*",
                        @"(.+?)(?:がいい|が良い|が聴きたい)(?:です|かな|な|ね|よ)*",
                        @"(?:何か|なにか|なんか)(.+)", @"(.+?)[、 　]*(?:お願いします|おねがいします|で|が)"],
            @"queue": @[@"(.+?)を?(?:次に|キューに|再生待ちに|待ち行列に)(?:追加|入れ|いれ|足し)?(?:して|て)?(?:ください|下さい|おいて)?", @"次[はに][、 　]*(.+?)"],
            @"without": @"(?:(.+?)(?:[、, 　]|だけど|けど)+)?(.+?)(?:の曲)?[はを]?(?:なし|無し|抜き|ぬき|以外)(?:で|に|の(?:曲|音楽))?",
            @"except": @"(.+?)(?:の曲)?(?:以外|抜き|ぬき|なし|無し)の(.+)",
            @"any": @"(?:何か|なにか|なんか|何でも|なんでも|なんでもいい|何でもいい|おまかせ|お任せ|任せる|適当に?|(?:いい|別の|他の|何か)?(?:曲|音楽|歌)|全部|(?:おすすめ|オススメ|お勧め)(?:の(?:曲|音楽|歌))?|次の曲)",
            @"fresh": @"(?:(?:何か)?(?:新しい|新しめの|目新しい|新鮮な|違う|知らない|まだ知らない|(?:まだ)?(?:聴いた|聞いた)ことの?ない)(?:曲|音楽|歌|もの|やつ|の|アーティスト)|新曲|新譜|新着)",
            @"known": @"(?:(?:いつもの|知っている|知ってる|おなじみの|お馴染みの|(?:私の|僕の|俺の)?好きな|(?:いつも|よく)(?:聴く|聞く|(?:聴いて|聞いて)い?る))(?:曲|音楽|歌|やつ)?)",
            @"hits": @"(?:(?:今)?(?:人気|話題|流行り|はやり|トレンド)の(?:曲|音楽|歌)|(?:今)?(?:流行っている|流行ってる|はやっている|はやってる)(?:曲|音楽|歌)|人気曲|ヒット(?:曲|チャート|ソング)|流行りの?)",
            @"liked": @"(?:(?:私の)?お気に入り(?:の(?:曲|音楽|歌))?|いいねした(?:曲|歌))(?:を?シャッフル)?",
            @"this": @"(?:もっと|他にも)?(?:(?:これ|この(?:曲|歌))(?:みたいな|に似た|と似た|っぽい|のような)|(?:こういう|こんな|似た|似たような)(?:感じの)?)(?:曲|音楽|歌|の|感じ|やつ)*",
            @"song": @"(?:これ|(?:この|今の)(?:曲|歌))",
            @"like": @"(.+?)(?:みたいな|っぽい|のような|に似た|と似た|(?<!藤井)風の(?=.))(?:曲|音楽|歌|アーティスト|バンド|感じ|の|やつ)*",
            @"by": @"(?:もっと)?(.+?)の(?:曲|歌|音楽|楽曲|ヒット曲|名曲)",
            @"some": @"(?:もっと)(.+)",
            @"more": @"(?:もっと|もう少し|もうちょっと|少し|ちょっと)(.+?)(?:曲|音楽|歌|感じ|やつ|の|に|して)*",
            @"degrees": @{@"静かな": @"静か", @"静か": @"静か", @"明るい": @"明るい", @"明るく": @"明るい", @"楽しい": @"楽しい", @"楽しく": @"楽しい", @"悲しい": @"悲しい", @"切ない": @"切ない", @"暗い": @"暗い", @"激しい": @"激しい", @"激しく": @"激しい", @"速い": @"アップテンポ", @"早い": @"アップテンポ", @"アップテンポな": @"アップテンポ", @"アップテンポ": @"アップテンポ",
                          @"遅い": @"スロー", @"ゆっくりな": @"スロー", @"ゆっくりした": @"スロー", @"ゆっくり": @"スロー", @"スローな": @"スロー", @"落ち着いた": @"落ち着いた", @"落ち着く": @"落ち着く", @"穏やかな": @"穏やか", @"元気な": @"元気", @"ノリのいい": @"ノリのいい", @"ノリの良い": @"ノリのいい", @"優しい": @"優しい", @"おしゃれな": @"おしゃれ"},
            @"sung": @"(?:歌詞|歌|ボーカル|声)(?:なし|無し|抜き|の(?:ない|入ってない))の?",
            @"moods": @"夏 冬 春 秋 恋 恋愛 失恋 桜 雨 夜 朝 夕方 深夜 海 クリスマス 正月 ドライブ 作業 作業用 勉強 睡眠 パーティー 運動 筋トレ ランニング 通勤 旅行 静か 明るい 楽しい 悲しい 切ない 暗い 激しい 元気 穏やか 癒し",
            @"genres": @"ジャズ ロック ポップ ポップス ヒップホップ ラップ クラシック ボサノバ レゲエ アニソン シティポップ テクノ ハウス メタル パンク フォーク 演歌 ブルース ソウル ファンク カントリー ラテン",
            @"instrumental": @"インストゥルメンタル",
        }};
    });
    return tables;
}

// The groups of `pattern` in `text` when it matches all of `plain`, the same text without accents; NSNull for one that is not there.
static NSArray *groups(NSString *pattern, NSString *plain, NSString *text) {
    if (!pattern) return nil;
    static NSCache<NSString *, NSRegularExpression *> *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [NSCache new]; });
    NSRegularExpression *expression = [made objectForKey:pattern];
    if (!expression) {
        expression = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"^(?:%@)$", pattern] options:NSRegularExpressionCaseInsensitive error:nil];
        [made setObject:expression forKey:pattern];
    }
    NSTextCheckingResult *match = [expression firstMatchInString:plain options:0 range:NSMakeRange(0, plain.length)];
    if (!match) return nil;
    NSMutableArray *found = [NSMutableArray array];
    for (NSUInteger i = 1; i < match.numberOfRanges; i++) {
        NSRange range = [match rangeAtIndex:i];
        [found addObject:range.location == NSNotFound ? NSNull.null : [text substringWithRange:range]];
    }
    return found;
}

static NSString *trimmed(NSString *text) {
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" 　\t\n.,!?¡¿\"“”„«»。、！？「」"]];
}

// The same places in both, or `text` itself.
static NSString *unaccented(NSString *text) {
    NSString *plain = [text stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    return plain.length == text.length ? plain : text;
}

// A request while it is taken apart, in one language.
@interface SGDJPhrase : NSObject
@property (nonatomic, strong) NSDictionary *table;
@property (nonatomic, copy) NSString *text, *plain;
@end

@implementation SGDJPhrase

- (void)setText:(NSString *)text {
    _text = trimmed(text).precomposedStringWithCanonicalMapping;
    _plain = _text;
    if (_table[@"accents"]) return;
    _plain = unaccented(_text);
}

- (NSArray *)groupsOf:(NSString *)name { return groups(_table[name], _plain, _text); }
- (BOOL)is:(NSString *)name { return [self groupsOf:name] != nil; }

// What the first of a list of patterns holds.
- (NSString *)held:(NSString *)name {
    for (NSString *pattern in _table[name]) {
        NSString *held = groups(pattern, _plain, _text).firstObject;
        if (held) return trimmed(held);
    }
    return nil;
}

- (NSString *)without:(NSString *)accented {
    return _table[@"accents"] ? accented : [accented stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil];
}

// Whether `text` names a mood and nothing else.
- (BOOL)mood:(NSString *)text {
    NSSet *moods = [NSSet setWithArray:[_table[@"moods"] componentsSeparatedByString:@" "]], *bland = [NSSet setWithArray:[_table[@"bland"] componentsSeparatedByString:@" "]];
    BOOL one = NO;
    for (NSString *word in [[self without:text] componentsSeparatedByString:@" "]) {
        if ([moods containsObject:word]) one = YES;
        else if (word.length && ![bland containsObject:word]) return NO;
    }
    return one;
}

@end

static SGDJRequest *readIn(NSDictionary *table, NSString *said) {
    SGDJPhrase *phrase = [SGDJPhrase new];
    phrase.table = table;
    phrase.text = [said stringByReplacingOccurrencesOfString:@"’" withString:@"'"];
    for (NSString *rest; (rest = [groups(@"(?:(?:hey|ok|dj)(?![a-z])[,、]? ?|(?:hola|salut|bonjour|hallo|ciao|ola|oi), )(.+)", phrase.plain, phrase.text) firstObject]); ) phrase.text = rest;
    if (!phrase.text.length) return nil;
    SGDJRequest *request = [SGDJRequest new];
    NSString *whole = phrase.text, *spoken = nil;   // what comes after a verb such as "pon", which can be a title too: "pon Sin Bandera"
    NSUInteger verb = 0;   // which of `strip` it was
    BOOL known = NO, talk = NO;   // something of this language was in it, and something before a verb

    // Before the talk goes, as "pon" is in both "pon Hello" and "pon Hello en la cola", and after it, for "por favor, pon Hello en la cola".
    for (NSUInteger i = 0; i < 6; i++) {
        NSString *queued = request.queue ? nil : [phrase held:@"queue"], *rest = queued;
        // The first of them is what comes before a verb, and the last one what comes after all.
        NSArray<NSString *> *strips = table[@"strip"];
        // After a verb only what stands behind it in the list goes: "pon Dame Tu Cosita" names the song with its "dame".
        for (NSUInteger one = spoken ? verb + 1 : 0; !rest && one < strips.count; one++) {
            rest = groups(strips[one], phrase.plain, phrase.text).firstObject;
            if (!rest) continue;
            if (!one) talk = YES;
            BOOL middle = one && one + 1 < strips.count;
            if (middle) verb = one;
            if (spoken || middle) spoken = trimmed(rest);
        }
        rest = trimmed(rest);
        if (!rest.length) break;
        known = YES;
        // "metti Il giorno dopo" can be a title.
        if (queued) request.orTitle = groups(@"\\S+ (.+ (?:despues|luego|depois|apres|danach|dopo))", phrase.plain, phrase.text).firstObject;
        phrase.text = rest;
        if (queued) {
            request.queue = YES;
            spoken = nil;
            whole = phrase.text;   // what is queued can be a title, the words around it are none
        }
    }
    if (request.queue && [phrase is:@"song"]) { request.again = YES; return request; }

    NSString *sung = table[@"sung"];
    if (sung) {
        NSRange range = [phrase.plain rangeOfString:table[@"accents"] ? sung : [NSString stringWithFormat:@"\\b%@\\b", sung] options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
        if (range.length) {
            known = YES;
            phrase.text = [phrase.text stringByReplacingCharactersInRange:range withString:table[@"instrumental"] ?: @"instrumental"];
        }
    }

    NSArray *except = [phrase groupsOf:@"except"], *without = except ? @[except[1], except[0]] : [phrase is:@"fresh"] ? nil : [phrase groupsOf:@"without"];   // "Musik, die ich nicht kenne"
    if (without) {
        request.without = trimmed(without[1]);
        request.title = spoken ?: whole;
        phrase.text = without[0] == NSNull.null ? @"" : without[0];
        known = YES;
        if (!phrase.text.length) return request;
    }

    if ([phrase is:@"any"]) { if (!request.without) request.title = nil; return request; }
    if ([phrase is:@"liked"]) { request.liked = YES; request.title = nil; return request; }
    if ([phrase is:@"this"]) { request.playing = YES; request.title = nil; return request; }
    NSDictionary<NSString *, NSNumber *> *kinds = @{@"fresh": @(SGDJKindNew), @"known": @(SGDJKindFamiliar), @"hits": @(SGDJKindPopular)};
    for (NSString *name in kinds) if ([phrase is:name]) { request.kind = kinds[name]; request.title = nil; return request; }

    NSString *more = [phrase groupsOf:@"more"].firstObject;
    NSString *degree = more ? table[@"degrees"][[phrase without:more]] : nil;
    if (degree || (more && !table[@"degrees"] && [phrase mood:more])) {
        request.words = degree ?: more;
        request.change = request.mood = YES;
        request.title = nil;
        return request;
    }

    NSString *like = [phrase groupsOf:@"like"].firstObject, *kind = like && ([phrase mood:like] || [[table[@"genres"] componentsSeparatedByString:@" "] containsObject:like]) ? like : nil;
    if (kind) like = nil;   // "夏っぽい曲", which sounds like no artist
    NSString *by = like || kind ? nil : [phrase groupsOf:@"by"].firstObject, *some = kind ?: (like || by ? nil : [phrase groupsOf:@"some"].firstObject);
    if (by && groups(@"(?:\\S+ )?(?:(?:19|20)?[0-9]0(?:s|er|ern|年代)?|sesenta|setenta|ochenta|noventa|sessenta|oitenta|sessanta|settanta|ottanta|novanta|(?:sech|sieb|acht|neun)zigern?|cuna|ninar|fondo|fundo|fond|sottofondo)", [phrase without:by], by)) by = nil;   // "canciones de los 80" and "música de fondo" name no artist
    NSString *music = trimmed(like ?: by ?: some ?: phrase.text);
    if (like || by || some) known = YES;
    request.like = like != nil;
    request.mood = !like && [phrase mood:music];
    if (!known && !request.mood) return nil;
    if (!request.mood || request.without) request.title = spoken && ![spoken isEqualToString:music] ? spoken : whole;
    else if (talk && !spoken && ![music containsString:@" "]) request.title = whole;   // "Quiero Bailar"
    request.words = music.length ? music : phrase.text;
    return request;
}

SGDJRequest *SGDJReadIn(NSString *text, NSArray<NSString *> *languages) {
    // The patterns take seconds for a pasted page.
    if (text.length > 500) text = [text substringToIndex:500];
    // "Hey DJ" is said in any language, and "Djavan" is a name.
    text = groups(@"(?:hey|he|hei|ehi|ei|e ai|oye|ok|hola|salut|bonjour|hallo|ciao|ola|oi|ヘイ)[,、]? ?dj(?![a-z])[,、]? ?(.+)", unaccented(text), text).firstObject ?: text;
    for (NSString *language in languages) {
        NSString *code = [language componentsSeparatedByString:@"-"].firstObject;
        SGDJRequest *request = tables()[code] ? readIn(tables()[code], text) : nil;
        if ([code isEqualToString:@"en"]) {
            // Words that nothing was understood of can be another language's, and so can those after "no".
            SGDJRequest *english = SGDJRead(text);
            if (!english.without && (!english.words || english.title || english.queue || english.like || english.artist || english.album || english.change || english.kind || english.playing || english.liked)) request = english;
        }
        if (request) return request;
    }
    return SGDJRead(text);
}
