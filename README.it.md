# SkyWhisper

**Detta con la voce su Mac: tieni premuto un tasto, parla, rilascia. Il testo, già pulito, appare dove stai scrivendo.**

[🇪🇸 Español](README.md) · 🇮🇹 Italiano (questa pagina) · [🇬🇧 English](README.en.md)

---

## Cos'è

SkyWhisper è un'app per Mac con l'icona nella barra dei menu e, per scelta di progetto, anche con una finestra propria e l'icona nel Dock. La usi in qualsiasi altra app: un messaggio, un'email, un documento, il terminale.
Tutto il riconoscimento vocale e la pulizia del testo avvengono **sul tuo Mac**: la tua voce non viene mandata a nessun server.
È gratuita e il suo codice è aperto, con licenza MIT. L'ha creata Luca Parise (vedi «Creata da Luca Parise»).

## Cosa fa

- **Detta in qualsiasi app.** Tieni premuto il tasto ⌘ destro, parla e rilascia: SkyWhisper incolla il testo nel punto in cui si trova il cursore.
  Poi rimette negli Appunti quello che avevi copiato prima.
- **Mani libere.** Tocca due volte il tasto per far partire la registrazione senza tenerlo premuto; toccalo ancora per fermarla.
  Con **Esc** annulli e non viene incollato nulla. Un tocco involontario, troppo breve, viene ignorato.
- **Pulisce il testo.** Toglie esitazioni come «eh» o «este» (misurate sulla dettatura in spagnolo; non tutte: «bueno» o «o sea» possono restare, e anche «este» all'inizio della frase) e sistema la punteggiatura, senza rispondere a quello che dici e senza
  cambiare le tue parole. Per non farti aspettare, la pulizia ha un tempo limite: con il Mac molto occupato può non arrivare in tempo e allora il testo viene incollato senza pulirlo (in una prova con il Mac molto carico, 0 dettature su 30 sono state pulite). Puoi spegnere la pulizia e modificare le sue istruzioni.
- **Spagnolo, italiano e inglese.** Riconosce da solo la lingua di ogni dettatura tra queste tre.
- **Ti correggi mentre parli?** Se dici «alle sei, no, alle sette», viene incollato «alle sette».
- **Il tuo dizionario.** Aggiungi nomi propri e parole tecniche, e le sostituzioni che vuoi: SkyWhisper le applica a ogni dettatura. Se correggi
  una parola a mano, può ricordarsela.
- **Una finestra tutta tua.** *Libreria* con tutte le tue dettature (con ricerca, copia, riascolto dell'audio e testo grezzo accanto a quello pulito),
  dizionario, stile della pulizia, impostazioni e registro di funzionamento.
- **Parte da sola all'accensione**, se lo vuoi, e puoi cambiare il tasto della dettatura.

## Come si presenta

**Home: pronta a dettare, con la tua giornata a colpo d'occhio**

![Home: pronta a dettare, con la tua giornata a colpo d'occhio](docs/capturas/inicio-it.png)

**La pillola mentre parli**

![La pillola mentre parli](docs/capturas/pildora-escuchando-it.png)

**Libreria: tutte le tue dettature, con il loro audio e cosa è stato pulito**

![Libreria: tutte le tue dettature, con il loro audio e cosa è stato pulito](docs/capturas/biblioteca-it.png)

**Dizionario: parole e sostituzioni che impara dalle tue correzioni**

![Dizionario: parole e sostituzioni che impara dalle tue correzioni](docs/capturas/dic-reemplazos-it.png)

**Benvenuto: porta i tuoi dati da WhisperMax in un passo**

![Benvenuto: porta i tuoi dati da WhisperMax in un passo](docs/capturas/importar-whispermax-it.png)

*Schermate fatte con l'app stessa e con dati di esempio.*

## Perché esiste

SkyWhisper nasce per dettare ogni giorno in spagnolo, italiano e inglese, con tre idee fisse:

- **Tutto sul tuo Mac.** Il riconoscimento vocale e la pulizia del testo girano in locale: nessun server, nessun account, nessuna telemetria.
- **Nessun limite giornaliero.** Non dipende da un servizio online, quindi non c'è una quota di dettature che si esaurisce.
- **Gratuito e aperto.** Il codice è qui: puoi leggerlo, compilarlo e modificarlo (licenza MIT).

È condiviso perché anche altre persone che dettano ogni giorno possano usarlo e, se già usano WhisperMax, portare con sé quello che hanno già fatto (il dizionario e la cronologia) senza ricominciare da zero.

## Vieni da WhisperMax?

Puoi portare in SkyWhisper quello che hai già fatto in WhisperMax. È dentro l'app stessa: non serve installare altro né scrivere comandi.

**Cosa porta**

- **Il tuo dizionario:** le sostituzioni e le parole che avevi aggiunto. Aggiunge soltanto: quello che SkyWhisper aveva già non viene toccato, e una parola ripetuta entra una volta sola.
- **La tua istruzione di pulizia**, salvata e **non attivata** (puoi usarla da *Stile*). Viene salvata solo se SkyWhisper non ne aveva una.
- **La tua cronologia:** il testo di tutte le tue dettature, con data e durata. La durata è quella reale per le dettature di cui si porta l'audio; per le altre resta quella annotata da WhisperMax.
- **I tuoi audio, se vuoi:** la casella è spenta di fabbrica. Prima di portarli, l'app ti dice quanto occupano e quanto spazio libero hai; se non ci stanno, non li porta.

**Cosa non porta**

- Le tue credenziali di accesso e la tua sessione di WhisperMax: stanno nel Portachiavi del tuo Mac e SkyWhisper non lo legge.
- Il tuo tasto, la tua pulizia attivata e la posizione della pillola (la barra mobile che appare mentre detti): quello che hai in SkyWhisper non cambia.
- Le registrazioni che WhisperMax ha salvato senza arrivare a trascriverle (l'anteprima ti dice quante sono; non vengono trascritte) e gli audio la cui durata non corrisponde a quella della loro dettatura.

**Come si fa**

1. Installa SkyWhisper (vedi «Come si installa»). Se sul tuo Mac c'è la cartella dei dati di WhisperMax (`~/Library/Application Support/WhisperMax/`), la schermata di benvenuto lo propone nell'ultimo passaggio con il pulsante **«Porta i miei dati da WhisperMax»**. Più tardi, la stessa cosa si trova in *Impostazioni → Dati di WhisperMax*.
2. Premi il pulsante. SkyWhisper **prima guarda**, senza cambiare nulla, e ti mostra le cifre di ogni parte.
3. Spunta quello che vuoi portare e premi **Porta**. Lascia SkyWhisper aperta finché non ha finito.
4. Leggi il riepilogo: cosa è entrato, cosa c'era già e cosa non si è potuto portare. Ogni parte entra intera o non entra.

**Con il tuo Claude Code (facoltativo)**

Se usi Claude Code, puoi chiedergli di farlo insieme a te. Copia e incolla questo messaggio:

```text
Voglio passare da WhisperMax a SkyWhisper su questo Mac senza perdere nulla. Fallo tu dall'inizio alla fine e spiegami ogni passo in parole semplici.
1. Verifica che il Mac vada bene: chip Apple (M1 o successivo), macOS 14 o successivo e almeno 5 GB liberi. Se qualcosa non va, fermati e dimmelo.
2. Leggi la pagina di https://github.com/lucaparise04/skywhisper-app, soprattutto «Vieni da WhisperMax?», e segui esattamente quei passi.
3. Prima di tutto, fai una copia di sicurezza di ~/Library/Application Support/WhisperMax/ in una cartella nuova sulla mia Scrivania. Non scrivere, non spostare e non cancellare nulla dentro la cartella di WhisperMax, e non leggere il Portachiavi.
4. Scarica il programma di installazione da https://github.com/lucaparise04/skywhisper-app/releases/tag/v0.1.0, verifica la sua impronta con il file .sha256 che lo accompagna e aiutami a installarlo in Applicazioni.
5. Aprila e guidami nel benvenuto: i permessi (Microfono, Accessibilità e Monitoraggio dell'input) li do io; tu dimmi dove cliccare. Nell'ultimo passo, fammi premere «Porta i miei dati da WhisperMax» e leggimi le cifre dell'anteprima prima di portarli.
6. Verifica che sia arrivato tutto: confronta le cifre del riepilogo finale con quelle dell'anteprima e dimmele.
7. Quando confermo che SkyWhisper detta bene, chiudi WhisperMax con «Esci da WhisperMax» e, se è negli Elementi di login, toglila da lì. Non disinstallarla: lo decido io.
```

**Cosa conviene sapere**

- **WhisperMax non viene toccata.** SkyWhisper lavora su una copia dei suoi file, non scrive mai nella sua cartella e non apre il suo Portachiavi. Puoi ripeterlo quando vuoi: la seconda volta non aggiunge nulla.
- **Gli audio e i 30 giorni.** In un'installazione nuova, SkyWhisper conserva l'audio per 30 giorni; per questo, quando porti i dati, **entrano solo gli audio degli ultimi 30 giorni** e il riepilogo conta gli altri. Il testo di **tutte** le tue dettature entra sempre. Se vuoi portare tutti gli audio, scegli «Sempre» in *Impostazioni → Audio salvato* **prima** di portare.
- **WhisperMax resta aperta e usa lo stesso tasto (⌘ destro).** Se detti con entrambe aperte, il testo viene incollato due volte. Per chiuderla: la sua icona nella barra dei menu → **«Salir de WhisperMax»** (così si chiama quella voce nella sua interfaccia). Se il tuo tasto di SkyWhisper è un altro, non si disturbano. Quando finisce di portare i dati, l'app te lo ricorda.
- **Elementi login.** Da quello che abbiamo visto nella versione 0.1.3, WhisperMax non si aggiunge da sola a *Impostazioni di Sistema → Generali → Elementi login*. Se l'hai messa tu, toglila da quell'elenco perché non si apra all'accensione del Mac.
- **Se qualcosa non torna,** non viene toccato nulla: con dati di una versione di WhisperMax che SkyWhisper non capisce, o se WhisperMax stava scrivendo in quel momento, l'app te lo dice e non porta niente a metà.

**Cosa è stato provato e cosa no.** Con una WhisperMax inventata di 1.200 dettature e con una copia in sola lettura di una WhisperMax reale (circa 10.000 dettature), è entrato il 100 % delle sostituzioni, delle parole (senza ripetizioni) e della cronologia; ripeterlo non ha aggiunto nulla e la cartella di WhisperMax è rimasta identica, file per file. **Non verificato:** versioni di WhisperMax diverse dalla 0.1.3; macOS 14, 15 e 26; l'avviso «WhisperMax è ancora aperta» con l'app vera aperta (è stato provato con un rilevamento simulato); come si chiama la sua voce di uscita nelle altre lingue di macOS; il pulsante con un clic vero sulla finestra (le schermate sono state provate senza finestra).

## Cosa serve

| | |
|---|---|
| **Mac** | Con **chip Apple Silicon** (M1 o successivi). Non funziona sui Mac con processore Intel. |
| **macOS** | **14 (Sonoma)** o successivo. Provato su macOS 27; macOS 14, 15 e 26: **non verificato** finora. |
| **Spazio su disco** | Circa **4,8 GB** liberi in tutto, compresi 0,5 GB di margine: l'app (0,4 GB) e i modelli, la voce (1,6 GB) e la pulizia del testo (2,3 GB). Prima di scaricarli, la schermata di benvenuto richiede **4,4 GB liberi oltre all'app**: i 3,9 GB di modelli più 0,5 GB di margine. Su un Mac con **8 GB di memoria o meno** SkyWhisper usa la *modalità Leggera*: scarica solo la voce (la schermata di benvenuto richiede 2,1 GB liberi oltre all'app, circa 2,5 GB in tutto) e sistema il testo con regole; la pulizia completa è facoltativa. Su un vero Mac da 8 GB: **non verificato**. |
| **Internet** | Solo **la prima volta**, per scaricare i modelli. Dopo, SkyWhisper funziona anche senza connessione. |
| **Microfono** | Quello del Mac o quello di cuffie e AirPods. |

Per ora SkyWhisper è solo per Mac con chip Apple; la versione per Windows è in preparazione (senza data).

## Come si installa

I download sono nella sezione *Releases* di questo repository: <https://github.com/lucaparise04/skywhisper-app/releases>.

1. **Scarica** `SkyWhisper-<versione>-arm64.dmg` (circa 90 MB) dell'ultima versione e controlla che sia arrivato intero (vedi «Controllare il download» più sotto).
2. **Apri il `.dmg` e trascina SkyWhisper nella cartella Applicazioni** (`/Applications`) della stessa finestra. Installala lì e non aprirla dal `.dmg` né da un'altra cartella: in Applicazioni solo un amministratore può cambiarle i file. Nel `.dmg` c'è anche una guida «Prima volta» in italiano, spagnolo e inglese.
3. **Aprila da Applicazioni.** La prima volta macOS dirà che non può verificarla *(«Apple non ha potuto verificare che SkyWhisper sia privo di software dannoso»)*.
   È normale: l'app **non è notarizzata da Apple**, perché la notarizzazione richiede un account sviluppatore a pagamento e SkyWhisper è un progetto gratuito.
   Per aprirla comunque (una volta sola):
   - **macOS 15 o successivo:** *Impostazioni di Sistema → Privacy e sicurezza*, scorri fino a *Sicurezza* e premi **«Apri comunque»** accanto a SkyWhisper; inserisci la password se richiesta.
     Il pulsante compare solo dopo aver provato ad aprire l'app ed è disponibile per circa un'ora: se non lo vedi, riapri SkyWhisper e riprova.
   - **macOS 14 (Sonoma):** tieni premuto Control e fai clic su SkyWhisper → **Apri** → **Apri**. (Oppure lo stesso percorso nelle Impostazioni di Sistema.)
   - Se SkyWhisper ti chiede di spostarla in Applicazioni, fallo e riaprila da lì.
   > **Non verificato:** questi passaggi seguono ciò che Apple documenta per ogni versione; non sono ancora stati provati su un Mac reale con macOS 14, 15 o 26.
4. **La schermata di benvenuto** (sei passaggi) fa il resto: controlla che il tuo Mac vada bene (chip Apple, macOS 14 o successivo, spazio libero), **scarica i modelli** (SkyWhisper si collega a Hugging Face, a `huggingface.co` e alla sua rete di download `*.hf.co`, solo per scaricare i modelli e poi non usa più internet; puoi mettere in pausa, riprendere e passare al passaggio successivo mentre scarica),
   ti guida nelle **tre autorizzazioni**, ti fa scegliere **il tasto della dettatura** e **provare una dettatura** prima di chiudere. Puoi riaprirla quando vuoi da *Per iniziare…* nel menu della barra.

**Controllare il download.** Insieme al `.dmg` si scarica un file `.sha256`: è la sua impronta (SHA-256). La stessa somma è scritta nelle note della versione e nel [CHANGELOG.md](CHANGELOG.md), e le tre devono coincidere. Per controllare che il file sia arrivato intero, apri il Terminale nella cartella dei download e scrivi `shasum -a 256 -c SkyWhisper-<versione>-arm64.dmg.sha256`: deve rispondere «OK».

## Le tre autorizzazioni (e perché servono)

macOS protegge il microfono e il controllo del computer: SkyWhisper deve chiederti tre autorizzazioni. **Le dai tu, una per una**, in
*Impostazioni di Sistema → Privacy e sicurezza*. Se ne manca una, l'app te lo dice e ti porta alla pagina giusta con un pulsante.

1. **Microfono** — per ascoltare la tua voce quando tieni premuto il tasto. Il microfono si apre **solo mentre tieni premuto il tasto** e non resta mai aperto in sottofondo.
2. **Accessibilità** — per **incollare** il testo nell'app in cui stai scrivendo e per **annullare con Esc**. Senza questa autorizzazione SkyWhisper capirebbe cosa dici, ma non potrebbe scriverlo al posto tuo né annullare con Esc.
3. **Monitoraggio input** — per accorgersi di quando premi **il tasto della dettatura** (⌘ destro), anche mentre lavori in un'altra app. È un'autorizzazione di *solo
   ascolto*: l'app non può premere tasti per conto tuo con questa autorizzazione, e non salva sul disco quello che scrivi.
   > Cosa sappiamo e cosa no: il programma riceve i tasti che premi per riconoscere il tasto della dettatura, Esc e le combinazioni con il tasto della dettatura, e tiene in memoria (non su disco) gli ultimi 256 tasti premuti per individuare i guasti. A parte lo scaricamento dei modelli, l'app non ha codice che usi la rete.
   > Tutto questo è ciò che si legge nel codice: **non l'abbiamo misurato** con uno strumento indipendente.

Puoi revocare ognuna di queste autorizzazioni in qualsiasi momento dalle stesse impostazioni di macOS.

## Come si usa

| Gesto | Cosa succede |
|---|---|
| Tieni premuto **⌘ destro**, parla, rilascia | Il testo viene incollato dove si trova il cursore |
| **Doppio tocco** su ⌘ destro | Mani libere: registra finché non lo tocchi ancora |
| **Esc** (durante la registrazione) | Annulla: non viene incollato nulla |
| ⌘ destro + un'altra lettera (per esempio ⌘C) | Non registra: le tue scorciatoie funzionano come sempre |
| Un tocco brevissimo e involontario | Ignorato |

Nei campi password e dove macOS attiva l'*inserimento protetto*, SkyWhisper non incolla e te lo dice.

## Privacy: la tua voce non esce dal tuo Mac

- Il riconoscimento vocale e la pulizia del testo usano **modelli che girano sul tuo Mac**. Il programma che li esegue parte dentro un'area di macOS
  (*sandbox*) con **l'accesso alla rete bloccato**.
- L'app **non ha telemetria e non ha account**: nessuno sa che la usi.
- La rete serve **solo per scaricare i modelli** durante l'installazione, da Hugging Face (`huggingface.co`) e dalla sua rete di download (`*.hf.co`: il download viene reindirizzato lì).
- I tuoi dati restano nella cartella `~/Library/Application Support/SkyWhisper/`: impostazioni, dizionario, cronologia (un database SQLite) e gli audio delle dettature.
  **In un'installazione nuova l'audio viene conservato 30 giorni**; nelle impostazioni puoi scegliere 90 o 7 giorni, sempre o mai. Scaduto il periodo l'audio viene eliminato; il testo resta.
- **Il pacchetto si controlla da solo.** Prima di avviare il motore vocale, l'app installata controlla il sigillo di firma del proprio pacchetto: se qualcuno ha cambiato un file, non lo avvia e te lo dice in *Home*. **Limite:** non protegge da chi sostituisce l'intera app con un'altra firmata con un altro certificato; per questo conviene scaricarla solo da questo repository e installarla in Applicazioni. È stato provato con il motore vero e 6 pacchetti manipolati (tutti e 6 fermati); **non verificato** con l'app intera che si avvia.
- Per cancellare tutto, usa la disinstallazione dall'app (vedi «Disinstallare»): a mano restano dei residui.

## Domande frequenti

**Funziona senza internet?** Sì, dopo il primo avvio. Serve la rete solo per scaricare i modelli.

**Perché macOS dice che non può verificare l'app?** Perché non è notarizzata (vedi «Come si installa»). Il codice sorgente è in questo repository.

**Posso cambiare il tasto?** Sì, nelle impostazioni. Il tasto di fabbrica è ⌘ destro.

**Incolla anche nelle app strane?** Incolla simulando ⌘V, quindi funziona nelle app che accettano «Incolla». Se un'app non lo accetta, il testo resta comunque nella Libreria.

**Mi cancella gli Appunti?** No: copia il testo, incolla e rimette negli Appunti quello che c'era prima.

**Il testo della dettatura esce sbagliato.** Aggiungi la parola al *dizionario*, oppure correggila: SkyWhisper può imparare dalla correzione. Se pensi sia un difetto, apri una segnalazione (vedi sotto).

**In che lingua è l'interfaccia?** In **spagnolo, italiano o inglese**, secondo la lingua del tuo Mac (la prima della tua lista di lingue che SkyWhisper ha). Se il tuo Mac è in un'altra lingua (francese, tedesco…), l'interfaccia è in inglese. Non c'è un selettore dentro l'app: si cambia con la lingua del Mac oppure, solo per SkyWhisper, in *Impostazioni di Sistema → Generali → Lingua e zona → Applicazioni* (quest'ultimo: **non verificato**). La lingua di **ciò che detti** è un'altra cosa: SkyWhisper la riconosce da solo tra spagnolo, italiano e inglese, o tra quelle che scegli in *Stile → Le mie lingue*.

**Posso usarla su un Mac Intel?** No: i modelli di voce usano il chip Apple Silicon.

## Aggiornare

SkyWhisper **non si aggiorna da sola** e non cerca versioni su internet. Per aggiornare:

1. Scarica il `.dmg` della nuova versione da *Releases*.
2. Chiudi SkyWhisper (menu della barra → *Esci da SkyWhisper*), apri il `.dmg` e trascina SkyWhisper in Applicazioni, **sostituendo** la precedente.
3. Aprila. Impostazioni, dizionario, cronologia e audio, e i **modelli già scaricati**, restano come erano in `~/Library/Application Support/SkyWhisper/`: non devi scaricare niente di nuovo.

Se una nuova versione cambia il modo in cui si salvano i dati, SkyWhisper fa prima una copia nella cartella `respaldos` della sua cartella dei dati; dei dati di una versione più recente dell'app non si tocca mai nulla.

**Autorizzazioni.** Tutte le versioni sono firmate con lo stesso certificato, quindi macOS dovrebbe conservare le tre autorizzazioni. L'abbiamo verificato con due compilazioni diverse firmate allo stesso modo (la firma, che è ciò che macOS confronta, è risultata identica); **non l'abbiamo provato con macOS reale**.
Se dopo l'aggiornamento manca un'autorizzazione, l'app te lo dice: concedila di nuovo in *Impostazioni di Sistema → Privacy e sicurezza*.

La versione 0.1.0 **non ha *Verifica aggiornamenti***: ci si aggiorna scaricando la nuova versione da *Releases*, come sopra.

## Disinstallare

**Dall'app stessa (l'unico modo che toglie tutto):** *Impostazioni → Disinstalla → «Disinstalla SkyWhisper…»*. La finestra ti mostra, con la dimensione, ciò che viene tolto dalla tua cartella utente: i modelli, le tue dettature e la cronologia con il loro audio, impostazioni, dizionario e registri, le impostazioni salvate dal sistema, le cache, l'apertura all'avvio del Mac e l'app (nel Cestino). Hai:

- **«Elimina tutto»**, oppure **«Elimina solo i modelli»** (per recuperare spazio; quando riapri l'app, la schermata di benvenuto ti aiuta a scaricarli);
- una casella **«Conserva le mie dettature e la cronologia»**, che le lascia nella loro cartella nel caso la reinstalli;
- una casella **«Elimina anche le mie autorizzazioni di SkyWhisper»**; se non la spunti, le autorizzazioni (Microfono, Accessibilità e Monitoraggio input) restano nell'elenco di *Impostazioni di Sistema → Privacy e sicurezza* e li togli tu da lì.

L'abbiamo provato su una cartella utente di prova: 28 file di SkyWhisper prima e 0 dopo, e la cartella è tornata com'era prima della prima apertura. **Non verificato:** la casella per eliminare le autorizzazioni su un Mac reale.

**A mano**, se preferisci:

1. Chiudi SkyWhisper dalla barra dei menu.
2. Trascina **SkyWhisper** dalla cartella Applicazioni nel Cestino.
3. Per cancellare anche i tuoi dati e i modelli (alcuni GB): trascina nel Cestino la cartella `~/Library/Application Support/SkyWhisper/`.
   Si apre da Finder con **Vai → Vai alla cartella…** e incollando quel percorso.
4. **Cosa resta a mano.** Anche se fai i passaggi da 1 a 3, fuori da quella cartella restano questi residui (li toglie la disinstallazione dall'app; per toglierli tu, nel Finder con **Vai → Vai alla cartella…**):
   - `~/Library/Preferences/com.scalasai.skywhisper.plist` (le impostazioni salvate dal sistema);
   - `~/Library/Caches/com.scalasai.skywhisper` (cache);
   - `~/Library/Saved Application State/com.scalasai.skywhisper.savedState` (lo stato delle finestre);
   - `~/Library/Logs/SkyWhisper` (registri) e, se esistono, `~/Library/HTTPStorages/com.scalasai.skywhisper` e i rapporti di chiusura `SkyWhisper-…` in `~/Library/Logs/DiagnosticReports`;
   - se hai attivato l'apertura all'avvio del Mac, la sua voce in *Impostazioni di Sistema → Generali → Elementi login* (disattivala prima di eliminare l'app).

   Sono pochi file piccoli: in una delle nostre prove una cache dell'app pesava 2,2 MB. **Come lo sappiamo:** l'elenco viene dal codice del disinstallatore; in una cartella utente di prova, senza schermo, l'app non ha creato nulla fuori dalla sua cartella dei dati, quindi questi residui **non sono stati misurati su un Mac reale**.
5. Facoltativo: in *Impostazioni di Sistema → Privacy e sicurezza* togli SkyWhisper dalle liste di Microfono, Accessibilità e Monitoraggio input.

## Segnalare un problema o chiedere una cosa

Apri una segnalazione nella sezione **Issues** di questo repository: ci sono due moduli pronti, uno per gli errori e uno per le idee. Non allegare mai
audio o testi personali. Per questioni di sicurezza leggi [SECURITY.md](SECURITY.md).

## Per chi programma

- [docs/CONSTRUIR.md](docs/CONSTRUIR.md) — come compilare e provare l'app (in spagnolo).
- [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md) — come è fatta (in spagnolo).
- [CONTRIBUTING.md](CONTRIBUTING.md) — come contribuire (in spagnolo).
- [CHANGELOG.md](CHANGELOG.md) — cosa cambia in ogni versione (in spagnolo).
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) — i software, i modelli e il carattere tipografico di terzi, con le loro licenze (la stessa lista è anche dentro l'app e il `.dmg`, con i link adattati a quella cartella; non è lo stesso file byte per byte).

## Creata da Luca Parise

SkyWhisper è stata creata da Luca Parise.

- Instagram: <https://www.instagram.com/lucaparise.ai/>
- LinkedIn: <https://www.linkedin.com/in/lucaparisesarmiento>
- GitHub: <https://github.com/lucaparise04>

**Hai un'azienda?** Scalas AI automatizza i processi aziendali con l'intelligenza artificiale: <https://scalasai.com>

## Licenza

SkyWhisper è pubblicata con la **licenza MIT** ([LICENSE](LICENSE)): Copyright (c) 2026 Luca Parise.

**Il marchio.** Il nome «SkyWhisper» e la sua icona non sono coperti dalla licenza MIT (vedi [TRADEMARK.md](TRADEMARK.md)): una versione modificata deve avere un altro nome e un'altra icona.

I componenti di terzi che usa SkyWhisper conservano le loro licenze: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
