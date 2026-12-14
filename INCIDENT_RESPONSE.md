# 🚨 In caso di attacco

Cosa fare, in ordine, quando BCM è attaccato o si sospetta che lo sia. Scritto
il 2026-11-26. In italiano di proposito: è il documento da seguire sotto
pressione. Il ripristino vero e proprio è in [DISASTER_RECOVERY.md](DISASTER_RECOVERY.md);
qui c'è tutto quello che viene prima e dopo. Se invece è uscito un difetto noto
(una CVE) in un componente di BCM e nessuno ha attaccato: §9.

> **Regola d'oro: prima di cancellare o ricostruire, copia le prove.**
> E tieni un registro: ora, cosa hai visto, cosa hai fatto. Serve per capire,
> e per l'eventuale notifica al Garante.

```bash
# Collegarsi al server
ssh -i ~/.ssh/bcm_prod_key ubuntu@204.216.211.182
cd ~/bcm-v2/bcm-v2-docker
```

## 1. Come te ne accorgi

| Segnale | Da dove arriva |
|---|---|
| Sito giù o lentissimo | email di UptimeRobot |
| Backup o controlli notturni mancati | email di Healthchecks.io |
| "Account bloccato" a un utente | email automatica di BCM (troppi tentativi sbagliati) |
| "Nuovo accesso al tuo account" che l'utente non riconosce | email automatica di BCM (accesso da un tipo di dispositivo nuovo) |
| Molti eventi di sicurezza | resoconto settimanale; pagina Registro attività (admin) |
| File infetto caricato | log del backend (ClamAV) |
| Un cliente segnala dati strani, email che non ha mandato, accessi che non ha fatto | lui |
| Un difetto noto (CVE) in una libreria, un'immagine o il sistema | Dependabot (avviso o proposta), Trivy rosso il lunedì, notizie: vai al §9 |

## 2. Primi 15 minuti: quanto è grave?

| Livello | Cosa succede | Cosa fai |
|---|---|---|
| **A. Tentativi** | scansioni, password sbagliate, traffico strano, nessuno è entrato | osserva, blocca gli indirizzi (§3.1), annota |
| **B. Un account preso** | qualcuno è entrato con la password di un utente | blocca quell'accesso (§3.2), avvisa l'utente, controlla cosa ha fatto |
| **C. Server o dati compromessi** | codice eseguito sul server, database letto o modificato, segreti esposti | metti offline (§3.3), copia le prove (§4), poi §5-§7 per intero |
| **D. Attacco di massa (DDoS)** | il sito non risponde per troppo traffico, nessuno è entrato | §3.4 |

Nel dubbio tra due livelli, scegli il più grave.

## 3. Fermare l'attacco

### 3.1 Bloccare un indirizzo IP

Ogni richiesta al sito finisce nel registro di Caddy (il server web),
`/var/log/caddy/access.log`: un file al giorno, cancellato dopo 14 giorni.

```bash
# Chi ha fatto più richieste nel registro di oggi
sudo grep -o '"remote_ip":"[^"]*"' /var/log/caddy/access.log | sort | uniq -c | sort -rn | head -20
# Le richieste di un indirizzo, le ultime 50
sudo grep '"remote_ip":"<IP>"' /var/log/caddy/access.log | tail -50
# Gli indirizzi collegati in questo momento
sudo ss -tn state established '( sport = :443 )' | awk 'NR>1{sub(/:[0-9]+$/,"",$4); print $4}' | sort | uniq -c | sort -rn | head -20
# Cosa vede il backend: accessi falliti, blocchi, rifiuti
docker compose logs --since 1h backend | grep -i -E "fail|denied|locked|refused|rate" | tail -50
```

```bash
# Blocca un indirizzo (vale fino al riavvio del server)
sudo iptables -I INPUT 1 -s <IP> -j DROP
# Toglie il blocco
sudo iptables -D INPUT -s <IP> -j DROP
```

### 3.2 Un account usato da qualcun altro

1. Da BCM, come admin, pagina Utenti: cambia la password dell'utente (Modifica → Password), o eliminalo; annota l'ora. Una password nuova chiude subito tutte le sessioni aperte di quell'utente. Se servisse chiudere le sessioni di **tutti**, §5 (chiave dei login).
2. Se è un admin: la 2FA è obbligatoria, quindi chi è entrato aveva anche il codice. Trattalo come **livello C**.
3. Guarda nel Registro attività cosa ha fatto quell'utente da quando è entrato.

### 3.3 Mettere il sito offline

```bash
sudo systemctl stop caddy      # il sito smette di rispondere; i dati restano
sudo systemctl start caddy     # lo rimette online
```

Il database e il backend continuano a girare: puoi copiare le prove e fare il backup.
Se il server stesso è compromesso, non riavviarlo e non cancellarlo: §4, poi una VM nuova.

### 3.4 Attacco di massa (DDoS)

Il server da solo non regge un attacco di massa. In emergenza si mette davanti
**Cloudflare, piano gratuito**:

1. crea l'account Cloudflare e aggiungi il dominio `donatocorbacio.dev`;
2. Cloudflare copia i record DNS da Porkbun: controlla che il record `A` di `bcm` punti a `204.216.211.182` con la nuvola **arancione** (proxy attivo);
3. su Porkbun, sostituisci i nameserver con i due indicati da Cloudflare;
4. su Cloudflare: Sicurezza → attiva "Under Attack Mode" finché l'attacco dura.

**Conseguenze da sistemare dopo:** il traffico passa da un'azienda americana,
quindi vanno aggiornate l'informativa privacy (oggi dice che il sito non passa
da Cloudflare) e le pagine che parlano dei dati in Italia. Finita l'emergenza,
si valuta se tornare indietro.

## 4. Copiare le prove

Prima di qualsiasi ripristino o rotazione:

```bash
D=~/incidente-$(date +%Y%m%d-%H%M); mkdir -p $D
docker compose logs --since 72h --timestamps > $D/container.log
sudo journalctl -u caddy --since "72 hours ago" -o cat > $D/caddy.log
sudo cp /var/log/caddy/access*.log* $D/      # il registro delle richieste, 14 giorni
sudo journalctl --since "72 hours ago" > $D/sistema.log
sudo last -a > $D/accessi-ssh.txt; sudo lastb -a 2>/dev/null | head -500 > $D/accessi-ssh-falliti.txt
docker ps -a > $D/container.txt; sudo ss -tlnp > $D/porte.txt
bash ops/backup/backup.sh       # una fotografia del database e dei file, com'è adesso
```

Poi copia la cartella sul tuo computer (`scp -r`), fuori dal server.

## 5. Cambiare i segreti

Al **livello C** si considerano letti tutti i segreti del server. L'elenco e gli
script sono in [DISASTER_RECOVERY.md, sezione 7](DISASTER_RECOVERY.md#7-if-the-old-vm-was-compromised):
chiave dei login (JWT), password MySQL, Redis, chiave della 2FA, chiavi interne,
chiave di firma del servizio ML, chiavi Stripe, password della posta.

Per far scadere **tutte** le sessioni aperte, la nuova chiave dei login va messa
**senza** tenere la vecchia come "precedente".

E fuori dal server:

- SSH: crea una chiave nuova e togli la vecchia da `~/.ssh/authorized_keys`;
- Oracle Cloud, Porkbun, GitHub, Stripe, Healthchecks.io, UptimeRobot: cambia le password e controlla che la 2FA sia attiva;
- alla fine, un nuovo pacchetto di recupero: `bash ops/secrets/recovery-bundle.sh`.

## 6. Ripristinare

| Situazione | Cosa fare |
|---|---|
| Server compromesso | VM nuova: [DISASTER_RECOVERY.md](DISASTER_RECOVERY.md) dall'inizio, poi la sezione 7 |
| Dati modificati o cancellati, server sano | ripristino del database dal backup **precedente** all'attacco (DISASTER_RECOVERY.md, sezione 4) |
| Solo tentativi (livello A) | niente da ripristinare |

## 7. Avvisare

Se sono coinvolti **dati personali** (nomi, email, contratti, IBAN...) è una
violazione di dati personali secondo il GDPR. **Il tempo conta dal momento in
cui te ne accorgi.**

- **Per i dati dei clienti** (i loro contratti, fornitori, fatture): BCM li tratta
  per conto loro (responsabile del trattamento). Va avvisato **ogni cliente
  coinvolto senza ritardo** (art. 33.2 GDPR): sono loro a decidere se notificare
  il Garante. Aiutali con le informazioni che hai.
- **Per i dati degli account** (utenti, email, accessi) e degli abbonamenti, di cui
  BCM è titolare: **notifica al Garante entro 72 ore** (art. 33), dal servizio
  online sul sito del Garante (garanteprivacy.it, "Notifica di una violazione
  dei dati personali"), a meno che sia improbabile un rischio per le persone.
  Se non hai ancora tutte le informazioni, notifica comunque e completa dopo.
- **Se il rischio per le persone è alto** (es. password, IBAN, documenti
  esposti): avvisa anche le persone coinvolte (art. 34).
- **Sempre**, anche se non notifichi: scrivi cosa è successo, i dati
  coinvolti, cosa hai fatto (art. 33.5). Questo file di registro va tenuto.
- Se c'è un reato (accesso abusivo, estorsione): denuncia alla Polizia Postale
  (commissariatodips.it).

Prima di avere clienti paganti, far rivedere questa sezione al legale.

### Modello di email ai clienti

> Oggetto: Avviso di sicurezza su BCM
>
> Gentile cliente, il [data] alle [ora] abbiamo rilevato [cosa è successo, in una frase].
> I dati coinvolti sono [quali]. Non risultano coinvolti [quali no].
> Abbiamo già [cosa hai fatto: bloccato, cambiato le chiavi, ripristinato].
> Per sicurezza ti chiediamo di [cambiare la password / verificare gli IBAN dei fornitori / ...].
> Ti scriveremo di nuovo entro [quando] con gli aggiornamenti.
> Per qualsiasi domanda: [contatto].

## 8. Dopo

1. Capire **da dove è entrato**: dai log copiati al §4.
2. Chiudere la falla, con un test che la riproduca.
3. Scrivere in `handoff/` una pagina: cosa è successo, quando, come, cosa è cambiato.
4. Rimettere online solo quando la falla è chiusa e i segreti sono nuovi.

## 9. È arrivata una CVE

Una CVE è un difetto di sicurezza pubblicato in un componente: una libreria, un'immagine
Docker, un pacchetto del sistema. Non vuol dire che BCM sia colpito. **Una CVE richiede
decisioni, non solo un aggiornamento** (Paolo Rizzello, DevFest Bari 2026). Cinque passi,
in ordine; annota ognuno nel registro, come per un attacco.

### 9.1 Identificare: BCM usa quel componente, in quella versione?

Guarda la versione **in produzione**, non solo nel repository: è quella che conta.

```bash
# Backend: le librerie dentro il jar (qui Spring e BouncyCastle)
docker exec bcm-backend sh -c 'unzip -l /app/app.jar | grep -oE "BOOT-INF/lib/(spring-web|bcprov)[^ ]*"'
# Frontend: la versione di un pacchetto npm (qui Next.js)
docker exec bcm-frontend node -p 'require("next/package.json").version'
# Servizio ML: un pacchetto Python
docker exec bcm-ml pip show prophet
# Pacchetti del sistema: Alpine (backend, frontend, redis), Debian (clamav, ml),
# Oracle Linux (mysql)
docker exec bcm-redis sh -c 'apk info -v | grep -E "^libssl"'
docker exec bcm-clamav dpkg-query -W libssl3t64
docker exec bcm-mysql rpm -q openssl-libs
# Il server stesso (Ubuntu)
dpkg-query -W openssl
```

Per un quadro completo: l'elenco dei componenti (SBOM) che la CI del backend allega a ogni
build, e Trivy sulle immagini, lanciabile a mano da GitHub (Actions → Image scan → Run
workflow). Se il componente non c'è, o la versione è già corretta: annota e chiudi.

### 9.2 Valutare: nel nostro caso, quanto è grave?

Il punteggio della CVE (CVSS) è generico. Chiediti:

- **Il codice difettoso si usa davvero?** Una funzione che BCM non chiama, o un'opzione
  spenta, non è raggiungibile.
- **Chi può arrivarci?** Da internet senza login (grave), solo da utenti registrati, solo
  dall'interno della rete Docker, solo durante la build (quasi mai grave in produzione).
- **Servono condizioni particolari?** Sistema operativo, configurazione, una funzione
  attivata (ad esempio l'AI sperimentale, spenta in produzione).

| Esito | Cosa fai |
|---|---|
| Non coinvolti | annota il perché e chiudi |
| Coinvolti, rischio basso | correggi con il prossimo deploy (giorni) |
| Coinvolti, raggiungibile da internet | contieni subito (§9.3) e correggi in giornata |
| Già sfruttata su BCM | non è più una CVE ma un attacco: §2, livello C |

### 9.3 Contenere, se la correzione non è pronta

- **Spegnere una funzione**: le funzioni AI sperimentali sono già spente
  (`EXPERIMENTAL_AI_ENABLED=false`); altre si spengono togliendo il servizio dal deploy
  (ad esempio `docker compose stop ml`: il resto di BCM continua a funzionare).
- **Bloccare un percorso** in Caddy aggiungendo `respond /percorso/* 503` al sito in
  `/etc/caddy/Caddyfile`. Prima la copia, poi la validazione **come utente `caddy`** (con
  `sudo caddy validate` nascono log di root e la ricarica fallisce), poi la ricarica:

  ```bash
  sudo cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak
  sudo -u caddy caddy validate --config /etc/caddy/Caddyfile && sudo systemctl reload caddy
  # se qualcosa non va: sudo cp /etc/caddy/Caddyfile.bak /etc/caddy/Caddyfile && sudo systemctl reload caddy
  ```
- **Mettere il sito offline**, solo se il difetto è grave e raggiungibile da tutti: §3.3.

### 9.4 Correggere

1. Aggiorna alla versione corretta: la proposta di Dependabot, oppure a mano nel
   `pom.xml`, `package.json`, `requirements.txt` o `Dockerfile`.
   **Un pacchetto del sistema** (OpenSSL, libc...) senza un'immagine nuova: i Dockerfile lo
   aggiornano (`apk upgrade`, `apt-get upgrade`, `microdnf update`), ma Docker riusa i
   passaggi già fatti se il Dockerfile non è cambiato, e il pacchetto resterebbe vecchio.
   Ricostruisci senza memoria, scaricando di nuovo l'immagine di base (qui il backend;
   per un altro servizio cambia il nome):

   ```bash
   docker compose -f docker-compose.yml -f docker-compose.prod.yml build --pull --no-cache backend
   docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --no-deps backend
   ```

   Poi controlla con i comandi del §9.1 che la versione sia cambiata davvero.
2. Se il difetto è in una libreria portata da un'altra: forza la versione corretta (come per
   `commons-compress` nel `pom.xml`). Se la versione corretta non esiste ancora, resta
   contenuto.
3. CI verde, poi deploy dei soli servizi toccati. Se cambia una migrazione, anche `migrate`:

   ```bash
   cd ~/bcm-v2 && (cd bcm-v2-backend && git pull origin main)    # i repository toccati
   cd bcm-v2-docker && docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build --no-deps backend
   ```

### 9.5 Verificare

- Ripeti i comandi del §9.1 **in produzione**: la versione deve essere quella corretta in
  ogni container che la usa, non solo in uno.
- Dopo un deploy: container sani, nessun riavvio, log puliti, utenti e permessi dei volumi
  come prima (`docker exec bcm-backend id`, `ls -lnd /app/uploads`).
- Lancia Trivy a mano (Actions → Image scan): deve tornare verde.
- Scrivi in `handoff/STATUS.md` cosa è arrivato, l'esito della valutazione e cosa è
  cambiato.

### 9.6 Un caso vero: GHSA-2464-fhr4-w9xw (3 dicembre 2026)

Un avviso su Next.js: esecuzione di codice da remoto tramite l'ottimizzazione delle
immagini SVG, colpite le versioni da 16.0.0 a 16.4.0. **Identificare**: in produzione
Next.js 16.4.5 e `sharp` 0.35.5, cioè già le versioni corrette. **Valutare**: il difetto
riguarda solo Linux con glibc, mentre il container usa Alpine (musl), e BCM non usa
`next/image`. Esito: non coinvolti, nessuna modifica. Tempo: mezz'ora, senza toccare
la produzione.

### 9.7 Prevenire: componenti a fine vita

Un componente a fine vita (EOL) non riceve più correzioni: la prossima CVE resterà aperta.
Controlla le date su [endoflife.date](https://endoflife.date) quando aggiorni una versione
principale, e almeno ogni sei mesi.

| Componente | Versione | Correzioni fino a |
|---|---|---|
| Spring Boot | 4.1 | luglio 2027 |
| Next.js | 16 | ottobre 2027 |
| Python (servizio ML) | 3.12 | ottobre 2028 |
| Node.js | 26 | aprile 2029 |
| Ubuntu (server) | 24.04 | maggio 2029 |
| Redis | 7.4 | dicembre 2029 |
| MySQL | 8.4 | aprile 2032 |
| Java (Temurin) | 25 | settembre 2033 |

Date verificate il 2026-12-14. Il 14/12 l'immagine che compila il backend usava Java 26,
portato da Dependabot e a fine vita da settembre: ora è Java 25 LTS, e la CI del backend
fallisce se nel Dockerfile torna un Java non LTS.
