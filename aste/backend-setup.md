# Attivazione del backend AutoScelta Aste

Questa cartella contiene una demo pubblica e lo schema iniziale del backend. La demo non raccoglie dati personali e non accetta offerte reali.

## Cosa è già pronto

- Modulo grafico di registrazione con scelta Privato / Azienda-commerciante.
- Campi distinti per privati e operatori professionali.
- Controlli locali dimostrativi sulle offerte: rilancio minimo, importo e scadenza.
- Schema SQL iniziale per Supabase: profili, aste, offerte e preferiti.
- Funzione server-side `place_bid`: blocca le offerte tardive e quelle sotto il rilancio minimo, gestendo anche due richieste concorrenti sullo stesso lotto.
- Funzione `process_auction_clock`: avvia le aste programmate e chiude quelle scadute. Deve essere richiamata da un job pianificato.

## Attivazione necessaria

1. Creare un progetto Supabase e scegliere una regione UE disponibile.
2. Aprire il progetto, entrare in **SQL Editor** e incollare il contenuto di `backend-supabase.sql`, poi eseguirlo.
3. In **Authentication**, configurare registrazione con email e password e mantenere attiva la verifica dell'indirizzo email.
4. Configurare il job pianificato che richiama `select public.process_auction_clock();` una volta al minuto. La funzione è eseguibile solo dal ruolo server `service_role`; non esporre mai la relativa chiave nel browser.
5. Collegare l'interfaccia web al Project URL e alla publishable key (chiave pubblicabile). Le chiavi segrete restano esclusivamente lato server.

## Prima di un lancio reale

- Completare l'integrazione dell'SDK Auth e del database nel sito e testare registrazione, login, recupero password e verifica email.
- Preparare l'informativa privacy, termini del servizio e regolamento aste prima di raccogliere dati. Raccogliere solo dati necessari e indicare finalità, base giuridica, conservazione e diritti.
- Definire verifica dei profili aziendali e privati, documenti richiesti, moderazione dei veicoli e autenticità delle perizie.
- Definire prezzo di riserva, rilancio minimo, proroga anti-sniping, commissioni, eventuale cauzione, pagamenti, consegna, contestazioni e modalità di aggiudicazione.
- Far verificare gli obblighi amministrativi, fiscali e di settore applicabili al modello concreto di marketplace/asta in Italia.
- Eseguire test di sicurezza e concorrenza. La funzione SQL è un primo controllo tecnico, non una certificazione di sicurezza né un parere legale.

## Limiti del piano gratuito

Supabase pubblica un piano Free da 0 USD adatto a progetti ed esperimenti, con limiti di risorse e sospensione dei progetti inattivi. Per un servizio commerciale con aste e obblighi verso gli utenti non bisogna presumere che il piano gratuito sia sufficiente in modo continuativo: verificare limiti, backup, disponibilità e condizioni prima del lancio.

Fonti ufficiali:
- https://supabase.com/pricing
- https://supabase.com/docs/guides/auth
- https://supabase.com/docs/guides/database/postgres/row-level-security
- https://www.garanteprivacy.it/home/principi-fondamentali-del-trattamento
