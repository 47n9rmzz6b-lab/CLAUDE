#!/usr/bin/env python3
"""Contrôles automatiques de « Mes réels » : faits relevés à l'écran, requêtes reçues par Ollama, notes, réseau."""
import glob
import json
import os
import re
import subprocess
import sys

SMOKE = sys.argv[1]
HOME = os.path.expanduser("~")
NOTES = os.path.join(HOME, "Downloads/Mes réels")

facts = {}
for line in open("/tmp/facts.tsv", encoding="utf-8"):
    key, _, value = line.rstrip("\n").partition("\t")
    facts[key] = value
requests = sorted((json.loads(line) for line in open("/tmp/requests.jsonl", encoding="utf-8")), key=lambda r: r["seq"])
phases = [(name, int(seq)) for name, seq in (line.split() for line in open("/tmp/phases.txt", encoding="utf-8"))]


def in_phase(name):
    start = next((seq for phase, seq in phases if phase == name), None)
    if start is None:
        return []
    following = [seq for _, seq in phases[[phase for phase, _ in phases].index(name) + 1:]]
    end = following[0] if following else float("inf")
    return [r for r in requests if start < r["seq"] <= end]


def body(r):
    return r.get("body") or {}


def messages(r):
    return body(r).get("messages") or []


def kind(r):
    if r["path"] == "/api/generate":
        return "libérer"
    if r["path"].startswith("/api/embed"):
        return "index"
    if body(r).get("stream") is False:
        return "souvenirs" if body(r).get("format") else "titre"
    return "réponse"


def of(name, wanted):
    return [r for r in in_phase(name) if kind(r) == wanted]


def last(name):
    try:
        return json.loads(facts.get(name, "{}"))
    except json.JSONDecodeError:
        return {}


def question(name):
    """Dernier message envoyé au modèle pendant cette phase, extraits compris."""
    replies = of(name, "réponse")
    return messages(replies[-1])[-1]["content"] if replies else ""


def links(reply):
    return [url or "" for _, _, url in reply.get("sources", [])]


results = []


def check(name, ok, detail="", informative=False):
    results.append(f"[{'OK' if ok else 'INFO' if informative else 'ÉCHEC'}] {name}" + (f" — {detail}" if detail else ""))


check("Lancement : aucun modèle chargé", facts.get("lancement_charge") == "aucun", facts.get("lancement_charge"))
check("Bouton « Mes réels » présent", facts.get("lancement_bouton") == "oui")
check("Premier clic : demande le dossier", "jamais modifiées" in facts.get("panneau", ""), facts.get("panneau"))
check("Dossier retenu : Téléchargements/Mes réels", os.path.realpath(facts.get("dossier", "")) == os.path.realpath(NOTES) or facts.get("dossier", "").endswith("Downloads/Mes réels"), facts.get("dossier"))
missing = facts.get("manquants", "")
check("Bandeau : les deux modèles à télécharger, avec leur taille", "bge-m3 (1,2 Go)" in missing and "qwen3.5:9b (6,6 Go)" in missing, missing)
too_large = 7_620_000_000 > int(facts.get("memoire") or 0) * 2 / 3
check("Bandeau : modèle trop gros pour ce Mac signalé avant le téléchargement, seulement s'il l'est", ("trop gros pour la mémoire de ce Mac" in missing) == too_large, f"{int(facts.get('memoire') or 0) / 2**30:.0f} Go de mémoire")
check("Rien n'est envoyé tant qu'il manque un modèle", facts.get("manquants_envoi") == "0 index, 0 réponses", facts.get("manquants_envoi"))
check("Bandeau : seulement bge-m3 ensuite", "bge-m3" in facts.get("manquant_bge", "") and "qwen" not in facts.get("manquant_bge", ""), facts.get("manquant_bge"))
check("Téléchargement affiché dans le bandeau", "bge-m3" in facts.get("telechargement", ""), facts.get("telechargement"))
indexing = of("telechargement", "index")
count = sum(body(r).get("input_count", 0) for r in indexing)
check("Indexation lancée d'elle-même après le téléchargement", count > 40 and all(body(r).get("model", "").startswith("bge-m3") for r in indexing), f"{len(indexing)} requêtes, {count} passages, {sum(r.get('seconds', 0) for r in indexing):.0f} s")
check("Avancement de l'indexation affiché", "sur" in facts.get("indexation", ""), facts.get("indexation"), informative=True)
check("Index enregistré dans le dossier de l'app", int(facts.get("index_octets") or 0) > 100_000, facts.get("index_octets"))
check("Notes identiques après l'indexation (contenu, dates, droits)", facts.get("notes_apres_indexation") == "oui")

reply, asked = last("question_reponse"), (of("question", "réponse") or [{}])[-1]
system = next((m["content"] for m in messages(asked) if m["role"] == "system"), "")
check("Question : répond avec qwen3.5:9b", body(asked).get("model") == "qwen3.5:9b" and reply.get("modele") == "qwen3.5:9b", f"{body(asked).get('model')}")
check("Question : sans réflexion, coupée dans ce mode", body(asked).get("think") is False and facts.get("question_reflexion") == "oui", f"think={body(asked).get('think')!r}, bouton : {facts.get('question_reflexion')}")
check("Question : recherche avec bge-m3", any(body(r).get("model", "").startswith("bge-m3") for r in of("question", "index")), f"{[body(r).get('input') for r in of('question', 'index')]}")
check("Question : consignes (français, citations, rien d'inventé)", "en français" in system and "[R1]" in system and "sans rien inventer" in system)
check("Question : la bonne note est donnée au modèle", "farine de riz" in question("question"), question("question")[:160])
check("Question : aucun lien donné au modèle", "instagram.com" not in json.dumps(messages(asked)))
check("Question : note citée avec son lien Instagram", any("EXcrepes01" in url for url in links(reply)) and "citées" in facts.get("question_titre", ""), f"{reply.get('sources')}")
check("Question : lien visible à l'écran", "EXcrepes01" in facts.get("question_lien", ""), facts.get("question_lien"))
check("Question : contexte de 8 192 au plus", (body(asked).get("options") or {}).get("num_ctx", 1e9) <= 8192, f"{body(asked).get('options')}, {asked.get('response', {}).get('prompt_eval_count')} jetons lus")
check("Question : modèles chargés", "bge-m3" in facts.get("question_charge", "") and "qwen3.5:9b" in facts.get("question_charge", ""), facts.get("question_charge"), informative=True)
check("Suite : retrouve la même note", "farine de riz" in question("suite"), f"{last('suite_reponse').get('texte', '')[:200]!r}")

check("Recherche web coupée (bouton)", "réels" in facts.get("web_bouton", ""), facts.get("web_bouton"))
check("Recherche web coupée (raccourci clavier)", facts.get("web_apres_raccourci") == "non")
check("Menu des modèles : explication", "qwen3.5:9b" in facts.get("menu_modele", ""), facts.get("menu_modele"))
tools = [r["seq"] for r in requests if body(r).get("tools")]
check("Aucun outil web proposé au modèle", not tools, f"{tools}")
searches = open("/tmp/searx.log", encoding="utf-8").read().splitlines()
check("Aucune recherche web", not searches, f"{searches[:3]}")

absent = last("absent_reponse")
check("Nouvelle conversation : le mode reste activé", facts.get("absent_mode") == "oui")
check("Sujet absent : réponse à relire", bool(absent.get("texte")), f"{absent.get('texte')!r} ; notes montrées : {[t for _, t, _ in absent.get('sources', [])]}", informative=True)

added = [body(r).get("input_count") for r in of("changement", "index")]
check("Note ajoutée : trouvée à la question suivante", any("EXfuite99" in url for url in links(last("changement_reponse"))), f"{last('changement_reponse').get('texte', '')[:200]!r}")
check("Note ajoutée : elle seule est relue par bge-m3", bool(added) and added[0] == 1, f"passages envoyés : {added}")
check("Note retirée : son contenu n'est plus donné au modèle", "billes d'argile" not in question("changement") and bool(question("changement")), f"notes montrées : {[t for _, t, _ in last('retrait_reponse').get('sources', [])]}")

refusal = last("refus_reponse")
check("Refus faute de mémoire : expliqué en français", "Ce modèle demande 7,62" in (refusal.get("erreur") or "") and "Ce modèle demande" in facts.get("refus_ecran", ""), f"{refusal.get('erreur')!r}")

off, cut = last("coupe_reponse"), (of("mode-coupe", "réponse") or [{}])[-1]
check("Mode coupé : le modèle habituel répond", off.get("modele") == "qwen3:1.7b" and body(cut).get("model") == "qwen3:1.7b", f"{off.get('modele')}")
check("Mode coupé : la réflexion habituelle revient", body(cut).get("think") is True, f"think={body(cut).get('think')!r}")
check("Mode coupé : plus d'extraits, ni de repères [R…]", "Extraits des notes" not in json.dumps(messages(cut), ensure_ascii=False) and not re.search(r"\[R\d", json.dumps(messages(cut))))
check("Mode coupé : la recherche web reste bloquée dans cette conversation", facts.get("coupe_mode") == "oui" and "réels" in facts.get("coupe_web", ""), facts.get("coupe_web"))

check("Réglages : dossier affiché", "Mes" in facts.get("reglages_dossier", ""), facts.get("reglages_dossier"))
check("Réglages : nombre de notes", "43" in facts.get("reglages_notes", ""), facts.get("reglages_notes"))

check("Relance : aucun modèle chargé", facts.get("relance_charge") == "aucun", facts.get("relance_charge"))
check("Relance : rien à réindexer, donc rien de chargé", facts.get("relance_embed_avant") == facts.get("relance_embed_apres_clic") and facts.get("relance_charge_apres_clic") == "aucun",
      f"{facts.get('relance_embed_avant')} puis {facts.get('relance_embed_apres_clic')}, {facts.get('relance_charge_apres_clic')}")
check("Relance : répond avec la bonne note", any("EXlisbo14" in url for url in links(last("relance_reponse"))), f"{last('relance_reponse').get('texte', '')[:200]!r}")

check("Ollama distant : l'app s'y connecte bien", int(facts.get("distant_connecte") or 0) > 0, facts.get("distant_connecte"))
check("Ollama distant : refus expliqué", "ne quittent pas" in facts.get("distant_bandeau", ""), facts.get("distant_bandeau"))
check("Ollama distant : rien ne lui est envoyé", facts.get("distant_requetes") == "0 réponses, 0 index", facts.get("distant_requetes"))

check("Dossier oublié : index effacé", facts.get("oubli_index") == "effacé" and facts.get("oubli_dossier") == "aucun", f"{facts.get('oubli_index')}, {facts.get('oubli_dossier')}")
check("À la fin, notes identiques (contenu, dates, droits)", facts.get("notes_fin") == "oui", f"{facts.get('notes_nombre')} fichiers ; attributs : {facts.get('attributs')}")

remote = {}
for line in open("/tmp/connexions.txt", encoding="utf-8"):
    protocol, _, name = line.strip().partition(" ")
    target = name.split("->")[-1] if "->" in name else f"(écoute) {name}"
    remote[f"{protocol} {target}"] = remote.get(f"{protocol} {target}", 0) + 1
lan = subprocess.run(["ipconfig", "getifaddr", "en0"], capture_output=True, text=True).stdout.strip()
outside = [t for t in remote if not re.search(r"(127\.0\.0\.1|\[::1\]|localhost):11435$", t) and not (lan and t.endswith(f"{lan}:11436"))]
check("Réseau : l'app ne parle qu'à Ollama, sur ce Mac", bool(remote) and not outside, f"{remote}")

errors = [(r["seq"], r["path"], r.get("status"), r["response"].get("error")) for r in requests if (r.get("status", 200) >= 400 or r["response"].get("error")) and not r.get("simulated")]
check("Aucune erreur renvoyée par Ollama", not errors, f"{errors}")
crashes = glob.glob(os.path.join(HOME, "Library/Logs/DiagnosticReports/*OllamaChat*"))
check("Aucun plantage", not crashes, f"{crashes}")

summary = f"{sum(r.startswith('[OK]') for r in results)} OK, {sum(r.startswith('[ÉCHEC]') for r in results)} échec(s), {sum(r.startswith('[INFO]') for r in results)} info"
print("\n".join(results) + "\n" + summary)
with open(os.path.join(SMOKE, "verification.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(results) + "\n\n" + summary + "\n")

lines = ["# Faits"] + [f"{k} = {v}" for k, v in facts.items()] + ["", "# Requêtes"]
for r in requests:
    b = body(r)
    lines.append(f"#{r['seq']} {kind(r)} modèle={b.get('model')} ctx={(b.get('options') or {}).get('num_ctx')} think={b.get('think')!r} {r.get('seconds')} s statut={r.get('status')} "
                 f"entrées={b.get('input_count')} coupé={r.get('client_closed_after')} {r.get('relay_error', '')}")
    if kind(r) == "index":
        lines.append(f"    {b.get('input')}")
    if kind(r) in ("réponse", "titre", "souvenirs"):
        lines.append(f"    question : {str((messages(r) or [{}])[-1].get('content', ''))[-220:]!r}")
        lines.append(f"    réponse  : {r['response'].get('content', '')[:600]!r}")
with open(os.path.join(SMOKE, "diagnostics.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
