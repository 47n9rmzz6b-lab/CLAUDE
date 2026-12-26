"""Essai temporaire : bge-m3 et qwen3.5:9b sur les notes inventées, avec la recherche et les consignes de l'app.

  python3 reels_quality.py vecteurs           affiche les vecteurs (base64), pour régler la recherche hors ligne
  python3 reels_quality.py reponses 0 3       pose une question sur trois à partir de la première
"""
import array
import base64
import datetime
import json
import math
import re
import sys
import time
import unicodedata
import urllib.request

from make_reels import NOTE_WITHOUT_LINK, REELS, TRIPS

OLLAMA = "http://localhost:11434"
STOP = set("""les des une que qui est sont pour dans avec sur par pas plus mon ton son mes tes ses nos vos leur leurs cette ces aux du
utilisateur l'utilisateur moi toi lui elle nous vous ils elles suis the and for with that this user has have are was
quel quelle quels quelles comment pourquoi quand combien est what which how why when
le la un de et en au il je tu ce ou si ne me te se""".split())


def call(path, body, timeout=3000):
    request = urllib.request.Request(OLLAMA + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.load(response)


def terms(text):
    folded = "".join(c for c in unicodedata.normalize("NFD", text.lower()) if not unicodedata.combining(c))
    return [word for word in re.split(r"[^0-9a-zA-Zœæ]+", folded) if len(word) > 1 and word not in STOP]


def passages():
    """Mêmes passages que ceux de l'app : titre, propriétés, texte."""
    notes = []
    for code, title, author, date, tags, caption, transcript, kind in REELS:
        if kind == "A":
            details = [f"auteur : @{author}", f"date : {date}", f"tags : {tags}"]
            text = f"Légende\n{caption}\n\nTranscription\n{transcript}"
        elif kind == "B":
            details, text = [], f"🔗 Voir le réel par {author}\n\n{caption}\n\n{transcript}"
        else:
            title = caption.split("\n")[0][:60]
            details, text = [f"account : {author}", "likes : 1234"], f"{caption}\n\n{transcript}"
        notes.append({"code": code, "title": title, "note": title, "details": details, "text": text})
    for code, title, text in TRIPS:
        notes.append({"code": code, "title": title, "note": "Week-ends à faire", "details": [], "text": f"{title}\n{text}"})
    notes.append({"code": "sans-lien", "title": NOTE_WITHOUT_LINK[0], "note": NOTE_WITHOUT_LINK[0], "details": [], "text": NOTE_WITHOUT_LINK[1]})
    for reel in REELS:
        notes.append({"code": reel[0], "title": reel[1], "note": "Index", "details": [], "text": f"- {reel[1]}"})
    for note in notes:
        lines = [note["note"], note["title"] if note["title"] != note["note"] else "", *note["details"], note["text"]]
        note["searchable"] = "\n".join(line for line in lines if line)
    return notes


# Questions (la dernière est celle posée), puis codes des notes attendues.
QUESTIONS = [
    (["Quelle farine pour des crêpes sans gluten, et combien de temps de repos ?"], ["EXcrepes01"]),
    (["J'ai mal au dos le matin, qu'est-ce que je peux faire ?"], ["EXyoga09", "EXhanch13"]),
    (["Que disent mes réels sur la plomberie ?"], []),
    (["Résume ce que j'ai enregistré sur l'Italie"], ["EXrome15", "EXnaple42"]),
    (["Combien de mois d'épargne de précaution, et où la garder ?"], ["EXeparg31"]),
    (["Comment sauver une nappe tachée de vin ?", "Et si ça ne suffit pas ?"], ["EXtache20"]),
    (["What should I do to sleep better?"], ["EXsomme12"]),
    (["Donne-moi la recette du tiramisu"], []),
    (["Comment avoir une belle bosse sur les madeleines ?"], ["EXmadele02"]),
    (["Que faire à Lisbonne ?"], ["EXlisbo14"]),
    (["Comment éviter la queue au Colisée ?"], ["EXrome15"]),
    (["Des idées de dîner végétarien rapide ?"], ["EXcurry07", "EXpates03", "EXhoumo05"]),
    (["Quels conseils pour filmer avec mon téléphone ?"], ["EXfilme28", "EXaccro29"]),
    (["RECHERCHEX"], ["EXexcel35"]),
    (["Quelles plantes sont increvables ?"], ["EXplant24"]),
    (["Comment réparer une fuite sous l'évier ?"], []),
    (["Qui a gagné la Coupe du monde 2018 ?"], []),
    (["Quelles recettes ai-je enregistrées ?"], ["EXcrepes01", "EXmadele02", "EXpates03", "EXbatch04", "EXhoumo05", "EXpain06", "EXcurry07"]),
    (["Qu'est-ce que j'ai de @chef_lina_demo ?"], ["EXcrepes01", "EXmadele02", "EXpates03"]),
    (["Comment sauver une nappe tachée de vin ?", "Donne-moi plus de détails"], ["EXtache20"]),
    (["Comment sauver une nappe tachée de vin ?", "Et pour régler ma selle de vélo ?"], ["EXvelo38"]),
    (["Quelle farine pour des crêpes sans gluten ?", "Combien de temps au frais ?"], ["EXcrepes01"]),
    (["Quelle farine pour des crêpes sans gluten ?", "Merci ! Et sinon, comment négocier mon salaire ?"], ["EXsalai32"]),
    (["J'ai mal aux genoux quand je pédale"], ["EXvelo38"]),
    (["Mon chien ne revient pas quand je l'appelle"], ["EXchien39"]),
    (["Comment faire un bon café ?"], ["EXcafe08"]),
    (["Quel temps fait-il à Paris demain ?"], []),
    (["Comment changer une roue de voiture ?"], []),
]


def queries(questions):
    if len(questions) == 1:
        return [questions[-1]]
    return [questions[-1], "\n".join(question[:500] for question in questions[-3:])]


def embed(texts):
    vectors = []
    for start in range(0, len(texts), 16):
        vectors += call("/api/embed", {"model": "bge-m3", "input": texts[start:start + 16]})["embeddings"]
    return vectors


def bm25(query, documents, k1=1.4, b=0.75):
    wanted = set(terms(query))
    average = sum(map(len, documents)) / len(documents)
    frequency = {term: sum(term in words for words in map(set, documents)) for term in wanted}
    scores = []
    for words in documents:
        score = 0
        for term in wanted:
            tf = words.count(term)
            if tf:
                df = frequency[term]
                idf = math.log(1 + (len(documents) - df + 0.5) / (df + 0.5))
                score += idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * len(words) / max(average, 1)))
        scores.append(score)
    return scores


def hits(texts, vectors, notes, matrix, documents):
    scores = [0] * len(notes)
    for rank, (text, vector) in enumerate(zip(texts, vectors)):
        keyword = bm25(text, documents)
        best = max(max(keyword), 1e-300)
        for i, note in enumerate(notes):
            meaning = sum(a * b for a, b in zip(matrix[i], vector))
            scores[i] = max(scores[i], (1 if rank == 0 else 0.9) * (0.7 * meaning + 0.3 * keyword[i] / best))
    kept, groups = 0, []
    for i in sorted(range(len(notes)), key=lambda i: -scores[i]):
        group = next((g for g in groups if g["code"] == notes[i]["code"]), None)
        if group is None and len(groups) == 8:
            continue
        if group and len(group["texts"]) == 3:
            continue
        if groups and kept + len(notes[i]["text"]) > 12000:
            break
        kept += len(notes[i]["text"])
        if group:
            group["texts"].append((i, notes[i]["text"]))
        else:
            groups.append({"code": notes[i]["code"], "title": notes[i]["title"], "details": notes[i]["details"], "score": scores[i], "texts": [(i, notes[i]["text"])]})
    return groups


SYSTEM = """Date du jour : {date}.

L’utilisateur interroge ses réels Instagram, enregistrés sous forme de notes. Des extraits de ces notes \
accompagnent sa question. Réponds en français, uniquement à partir de ces extraits. \
Après chaque information, cite la note dont elle vient avec son repère entre crochets, par exemple [R1]. \
N’écris aucune adresse web : l’application ajoute les liens Instagram sous ta réponse. \
Si les extraits ne répondent pas à la question, dis-le clairement, sans rien inventer."""


def prompt(groups, question):
    text = "Extraits des notes de réels :\n"
    for number, group in enumerate(groups, 1):
        details = f" ({' ; '.join(group['details'])})" if group["details"] else ""
        joined = "\n[…]\n".join(t for _, t in sorted(group["texts"]))
        text += f"\n[R{number}] « {group['title']} »{details}\n{joined}\n"
    return text + "\n\nQuestion de l’utilisateur :\n" + question


def main():
    notes = passages()
    matrix = embed([note["searchable"] for note in notes])
    if sys.argv[1] == "vecteurs":
        rows = [("P", note["code"], vector) for note, vector in zip(notes, matrix)]
        texts = [(i, text) for i, (questions, _) in enumerate(QUESTIONS) for text in queries(questions)]
        rows += [("Q", str(i), vector) for (i, _), vector in zip(texts, embed([text for _, text in texts]))]
        print("dimensions", len(matrix[0]), "norme", round(math.sqrt(sum(v * v for v in matrix[0])), 4))
        for kind, name, vector in rows:
            print("VEC", kind, name, base64.b64encode(array.array("f", vector).tobytes()).decode())
        return

    offset, step = int(sys.argv[2]), int(sys.argv[3])
    documents = [terms(note["searchable"]) for note in notes]
    print(json.dumps({k: v for k, v in call("/api/show", {"model": "qwen3.5:9b"})["model_info"].items() if not k.startswith("tokenizer")}, ensure_ascii=False))
    print("capacités :", call("/api/show", {"model": "qwen3.5:9b"}).get("capabilities"))
    date = datetime.date.today().strftime("%d/%m/%Y")
    for number, (questions, expected) in list(enumerate(QUESTIONS[:9]))[offset::step]:
        texts = queries(questions)
        groups = hits(texts, embed(texts), notes, matrix, documents)
        print(f"\n######## {number} | {questions[-1]}")
        print("attendu :", expected, "| trouvé :", [(g["code"], round(g["score"], 2)) for g in groups])
        messages = [{"role": "system", "content": SYSTEM.format(date=date)}]
        for question in questions[:-1]:
            messages += [{"role": "user", "content": question},
                         {"role": "assistant", "content": "Tamponnez sans frotter, versez de l'eau gazeuse, puis couvrez de sel et attendez dix minutes."}]
        messages.append({"role": "user", "content": prompt(groups, questions[-1])})
        for think in ([False, True] if number in (0, 2, 3) else [False]):
            start = time.time()
            reply = call("/api/chat", {"model": "qwen3.5:9b", "messages": messages, "stream": False, "think": think,
                                       "options": {"num_ctx": 8192}})
            message = reply["message"]
            print(f"--- think={think} | {time.time() - start:.0f} s | lus {reply.get('prompt_eval_count')} jetons à {reply.get('prompt_eval_count', 0) / max(reply.get('prompt_eval_duration', 1) / 1e9, 1e-9):.1f}/s"
                  f" | écrits {reply.get('eval_count')} à {reply.get('eval_count', 0) / max(reply.get('eval_duration', 1) / 1e9, 1e-9):.1f}/s | fin : {reply.get('done_reason')}")
            if message.get("thinking"):
                print("[réflexion :", len(message["thinking"]), "caractères]", message["thinking"][:400].replace("\n", " "), "…")
            print(message["content"], flush=True)
    print(json.dumps(json.load(urllib.request.urlopen(OLLAMA + "/api/ps")), ensure_ascii=False)[:900])


main()
