// Nessun import: è una funzione pura, la firma la vuole Riverpod.

/// **Niente ritentativi automatici sui cataloghi.**
///
/// ⚠️ Riverpod 3 ritenta **da solo** ogni provider asincrono che fallisce, con
/// un'attesa che raddoppia — e mentre ritenta lo stato resta `loading`. Quindi:
///
///  * `ref.read(provider.future)` **non si completa mai** finché il pannello
///    continua a rispondere male, e chi lo aspetta resta appeso per sempre;
///  * una schermata che mostra `.when(error: ...)` non arriva mai all'errore:
///    resta a girare.
///
/// È la causa vera di «rimane bloccata sulla schermata di update» (83° giro,
/// misurato in un test isolato: due tentativi in 300 ms, stato sempre
/// `loading`, future mai completato). Il `try/catch` attorno all'await non
/// c'entrava niente: non veniva lanciato nulla, semplicemente non tornava.
///
/// Qui un pannello che non risponde è la normalità, non un'eccezione da
/// mascherare: l'app ha già i suoi modi di dirlo — le schermate con "Riprova",
/// il riquadro dell'aggiornamento — e tutti presuppongono che l'errore
/// **arrivi**. Meglio un errore subito che uno spinner per sempre.
///
/// Va messo su ogni provider che qualcuno possa **aspettare** (`.future`) o di
/// cui si mostri lo stato d'errore.
Duration? mai(int tentativo, Object errore) => null;
