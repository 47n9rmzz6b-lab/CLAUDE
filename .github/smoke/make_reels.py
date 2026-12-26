"""Notes de réels entièrement inventées (comptes, liens et textes), pour les essais de l'app.

`python3 make_reels.py <dossier>` les écrit comme le feraient plusieurs exports différents.
"""
import os
import sys

# code, titre, compte, date, mots-clés, légende, transcription, format d'export
REELS = [
    ("EXcrepes01", "Crêpes sans gluten", "chef_lina_demo", "2025-02-02", "cuisine, sans gluten",
     "La recette que je fais tous les dimanches 🥞 Enregistre ce réel pour la Chandeleur ! #crepes #sansgluten",
     "Pour douze crêpes, tu mélanges deux cents grammes de farine de riz avec trois œufs et une pincée de sel. Tu verses quarante centilitres de lait petit à petit, puis deux cuillères à soupe de fécule de maïs, c'est elle qui rend la crêpe souple. Le secret, c'est le repos : trente minutes minimum au frais. Ensuite une poêle bien chaude, une minute de chaque côté.", "A"),
    ("EXmadele02", "La bosse parfaite des madeleines", "chef_lina_demo", "2025-02-16", "cuisine, goûter",
     "On me demande toujours comment j'obtiens cette bosse 😍 Tout est une question de température.",
     "La bosse, c'est un choc thermique. Tu prépares ta pâte et tu la laisses au moins deux heures au réfrigérateur, dans le moule beurré. Le four est à deux cent vingt degrés quand tu enfournes, tu laisses quatre minutes, puis tu baisses à cent soixante-dix pour six minutes. Et tu démoules tout de suite, sinon elles sèchent.", "A"),
    ("EXpates03", "Pâtes au citron en dix minutes", "chef_lina_demo", "2025-03-04", "cuisine, rapide, végétarien",
     "Le dîner de flemme absolue 🍋 Trois ingrédients et une seule casserole.",
     "Pendant que tes spaghettis cuisent, tu râpes le zeste d'un citron non traité et cent grammes de parmesan. Tu gardes une louche d'eau de cuisson, tu verses tout sur les pâtes hors du feu et tu mélanges très vite : l'amidon fait une crème sans crème. Un tour de poivre et c'est prêt.", "A"),
    ("EXbatch04", "Batch cooking : cinq dîners en deux heures", "maman_organisee_demo", "2025-01-12", "cuisine, organisation",
     "Mon dimanche type pour ne plus me demander « on mange quoi ce soir ? » 🥕",
     "Je commence toujours par le four : une plaque de légumes racines et une plaque de cuisses de poulet. Pendant ce temps je fais cuire un kilo de riz et une grosse soupe. À la fin j'ai cinq boîtes : bowl, soupe, riz sauté, gratin et salade composée. Les boîtes en verre se gardent quatre jours, le reste va au congélateur.", "A"),
    ("EXhoumo05", "Houmous ultra lisse", "table_levant_demo", "2025-04-20", "cuisine, végétarien, apéro",
     "Jamais plus de houmous granuleux 🙌",
     "Deux astuces. La première : une demi-cuillère de bicarbonate dans l'eau de cuisson des pois chiches, la peau se détache toute seule. La deuxième : tu mixes le tahini et le citron avec des glaçons avant d'ajouter les pois chiches. Le froid rend la crème blanche et aérienne.", "A"),
    ("EXpain06", "Pain maison sans pétrissage", "farine_et_levain_demo", "2025-05-03", "cuisine, pain",
     "4 ingrédients, 5 minutes de travail, et une croûte de boulanger 🍞",
     "Quatre cent trente grammes de farine, une pincée de levure, dix grammes de sel, trente-cinq centilitres d'eau. Tu mélanges à la cuillère et tu oublies le saladier pendant dix-huit heures. Le lendemain, cuisson dans une cocotte en fonte préchauffée à deux cent quarante degrés : trente minutes avec le couvercle, quinze minutes sans.", "A"),
    ("EXcurry07", "Curry de pois chiches express", "table_levant_demo", "2025-06-11", "cuisine, végétarien, rapide",
     "Végétarien, pas cher et prêt en vingt minutes 🌱 Dis-moi en commentaire si tu l'essaies.",
     "Un oignon, deux gousses d'ail et une cuillère de pâte de curry dans une poêle. Tu ajoutes une boîte de pois chiches, une boîte de tomates concassées et une petite brique de lait de coco. Quinze minutes à feu doux, une poignée d'épinards à la fin, et tu sers avec du riz.", "A"),
    ("EXcafe08", "Réussir son café filtre V60", "barista_du_coin_demo", "2025-03-22", "café",
     "Ton café est amer ? C'est sûrement l'eau ☕️",
     "Quinze grammes de café moulu moyen pour deux cent cinquante millilitres d'eau. L'eau est à quatre-vingt-quatorze degrés, jamais bouillante. Tu verses d'abord cinquante grammes et tu attends trente secondes, le café gonfle, c'est la préinfusion. Puis tu verses en spirale. En tout, trois minutes.", "A"),
    ("EXyoga09", "Cinq postures de yoga pour le dos", "yoga_avec_nour_demo", "2025-01-27", "yoga, dos, matin",
     "Dix minutes le matin et ton dos te dira merci 🧘 À faire à jeun, sans forcer.",
     "On commence par le chat et la vache, dix respirations. Ensuite la posture de l'enfant, bras loin devant. Puis le cobra, doucement, sans pousser sur les mains. Quatrième posture : la torsion allongée, trente secondes de chaque côté. On termine jambes contre le mur, deux minutes. Si tu as une douleur aiguë, tu consultes d'abord.", "A"),
    ("EXcourse10", "Courir cinq kilomètres en huit semaines", "cours_toujours_demo", "2025-04-02", "sport, course à pied",
     "Tu pars de zéro ? Ce programme est pour toi 🏃 #running #debutant",
     "Trois séances par semaine, jamais deux jours de suite. La première semaine, tu alternes une minute de course et deux minutes de marche, huit fois. Chaque semaine tu ajoutes une minute de course. La règle d'or : tu dois pouvoir parler en courant. Si tu es essoufflé, tu vas trop vite.", "A"),
    ("EXgaina11", "Gainage : trois exercices sans matériel", "cours_toujours_demo", "2025-05-19", "sport, abdos",
     "6 minutes, 0 matériel, et des abdos qui travaillent vraiment 🔥",
     "Planche sur les coudes, quarante secondes, les fesses serrées. Repos vingt secondes. Planche latérale, trente secondes de chaque côté. Et le dead bug : sur le dos, bras et jambe opposés qui descendent lentement, dix répétitions. Tu fais trois tours.", "B"),
    ("EXsomme12", "La règle 10-3-2-1 pour s'endormir", "doc_sommeil_demo", "2025-02-10", "sommeil, santé",
     "Tu tournes dans ton lit pendant des heures ? Teste ça une semaine 😴",
     "Dix heures avant le coucher : plus de café. Trois heures avant : plus de repas lourd ni d'alcool. Deux heures avant : plus de travail. Une heure avant : plus d'écran. Et la chambre à dix-huit degrés. Le plus important reste l'heure de lever : la même tous les jours, même le dimanche.", "A"),
    ("EXhanch13", "Hanches raides après une journée assise", "yoga_avec_nour_demo", "2025-06-01", "mobilité, télétravail",
     "Assis huit heures par jour ? Trois mouvements à faire entre deux réunions 💻",
     "Fente basse, genou au sol, bassin vers l'avant : quarante secondes par côté. Ensuite la posture du pigeon sur ta chaise, cheville sur le genou, tu penches le buste. Et pour finir, dix squats lents en gardant les talons au sol. Fais-le toutes les deux heures.", "A"),
    ("EXlisbo14", "Lisbonne en trois jours", "valise_legere_demo", "2025-03-30", "voyage, Portugal",
     "Le guide que j'aurais aimé avoir avant de partir 🇵🇹 Enregistre-le pour ton prochain week-end.",
     "Jour un : Alfama à pied, tôt le matin, et le tram vingt-huit avant neuf heures, sinon c'est bondé. Le coucher de soleil se regarde au miradouro da Senhora do Monte. Jour deux : Belém, la tour et les pastéis encore chauds. Jour trois : LX Factory, puis la plage de Cascais, à quarante minutes de train. Prends la carte Viva Viagem pour les transports.", "A"),
    ("EXrome15", "Visiter le Colisée sans faire la queue", "valise_legere_demo", "2025-04-14", "voyage, Italie",
     "J'ai attendu trois heures la première fois. Plus jamais 😅",
     "Réserve ton billet trente jours avant sur le site officiel, les créneaux partent en quelques minutes. Choisis le premier de la journée, à huit heures trente. Le billet inclut le Forum et le Palatin : entre par le Palatin, il n'y a presque personne. Et évite le premier dimanche du mois, c'est gratuit donc bondé.", "A"),
    ("EXjapon16", "Le Japon avec un petit budget", "valise_legere_demo", "2025-05-25", "voyage, Japon, budget",
     "Deux semaines pour moins cher que tu ne le crois 🇯🇵",
     "Le pass de train n'est plus rentable pour tout le monde depuis la hausse : compare avec les bus de nuit. Mange dans les supérettes, les onigiris coûtent moins d'un euro. Dors en hôtel capsule la semaine et en auberge le week-end. Et pars en novembre : moins de monde et les érables rouges.", "A"),
    ("EXcabin17", "Deux semaines dans une valise cabine", "valise_legere_demo", "2025-06-20", "voyage, valise",
     "Plus jamais de bagage en soute ✈️",
     "La règle 5-4-3-2-1 : cinq hauts, quatre bas, trois paires de chaussures dont celle que tu portes, deux sacs, un chapeau. Tu roules les vêtements au lieu de les plier et tu glisses les chaussettes dans les chaussures. Les liquides en flacons de cent millilitres, dans un sac transparent d'un litre.", "A"),
    ("EXdraps18", "Plier un drap-housse en vingt secondes", "maman_organisee_demo", "2025-01-19", "maison, rangement",
     "Celui-là a changé mon placard 😂",
     "Tu glisses tes mains dans deux coins opposés, tu rabats l'un sur l'autre. Pareil avec les deux autres coins. Tu poses le drap à plat, les élastiques vers toi, et tu plies en trois dans la longueur, puis en trois dans l'autre sens. Tu obtiens un rectangle net qui tient debout.", "A"),
    ("EXcuisi19", "Gagner de la place dans une petite cuisine", "maman_organisee_demo", "2025-03-09", "maison, rangement, cuisine",
     "4 m² et tout tient, promis 🏠",
     "Une tringle sous les placards pour les ustensiles et les tasses. Les couvercles rangés debout dans un égouttoir à assiettes. Les épices dans un tiroir, étiquette vers le haut. Et des bacs transparents pour regrouper par usage : petit déjeuner, pâtisserie, apéritif. Ce que tu n'as pas utilisé depuis un an, tu le donnes.", "A"),
    ("EXtache20", "Sauver une nappe tachée de vin rouge", "astuces_de_mamie_demo", "2025-02-23", "maison, taches",
     "Surtout ne frotte pas ! 🍷",
     "Tu tamponnes avec un linge propre, tu ne frottes jamais. Tu verses de l'eau gazeuse, puis tu couvres la tache de sel et tu attends dix minutes. S'il reste une ombre, tu fais une pâte avec du bicarbonate et du vinaigre blanc, un quart d'heure, et tu laves à trente degrés. Pas de sèche-linge avant que la tache soit partie : la chaleur la fixe.", "A"),
    ("EXcompo21", "Un compost sans odeur sur le balcon", "balcon_vert_demo", "2025-04-08", "jardin, balcon, compost",
     "Oui, c'est possible en appartement 🌿 Deux bacs suffisent.",
     "Le secret, c'est l'équilibre : une part de déchets verts, comme les épluchures, pour deux parts de matière brune, carton et feuilles sèches. Tu mélanges une fois par semaine. Pas de viande ni de produits laitiers. Si ça sent mauvais, c'est trop humide : ajoute du carton.", "C"),
    ("EXtomat22", "Des tomates cerises en pot", "balcon_vert_demo", "2025-05-10", "jardin, balcon, potager",
     "Récolte de juillet à octobre sur un balcon plein sud 🍅",
     "Un pot de trente centimètres minimum, avec des billes d'argile au fond. Tu enterres la tige jusqu'aux premières feuilles, elle fera plus de racines. Un tuteur dès la plantation. Tu arroses au pied, le soir, jamais les feuilles. Et tu plantes du basilic à côté, il éloigne les pucerons.", "C"),
    ("EXbout23", "Bouturer un pothos dans l'eau", "balcon_vert_demo", "2025-06-05", "plantes, intérieur",
     "Une plante gratuite pour chaque ami 🪴",
     "Tu coupes juste sous un nœud, c'est la petite bosse brune sur la tige. Tu mets la bouture dans un verre d'eau, à la lumière mais sans soleil direct, et tu changes l'eau chaque semaine. Au bout de trois semaines les racines font cinq centimètres : tu peux la mettre en terre.", "C"),
    ("EXplant24", "Quatre plantes impossibles à tuer", "balcon_vert_demo", "2025-01-30", "plantes, intérieur",
     "Pour celles et ceux qui oublient d'arroser 😅",
     "La sansevieria, un arrosage par mois. Le zamioculcas, il supporte même un couloir sombre. Le pothos, qui te prévient en ramollissant ses feuilles. Et l'aspidistra, la plante des grands-mères, qui résiste au froid. Leur seul ennemi, c'est l'excès d'eau.", "C"),
    ("EXpeint25", "Peindre un mur sans traces de rouleau", "atelier_bricole_demo", "2025-03-15", "bricolage, peinture",
     "Les traces viennent presque toujours de là 👀",
     "Tu travailles par carrés d'un mètre, et tu croises : de haut en bas, puis de gauche à droite, puis tu lisses de haut en bas sans recharger. Tu ne reviens jamais sur une zone qui commence à sécher. Un rouleau à poils de douze millimètres pour un mur lisse, et deux couches fines plutôt qu'une épaisse.", "A"),
    ("EXmeubl26", "Redonner vie à un vieux buffet en bois", "atelier_bricole_demo", "2025-05-28", "bricolage, bois",
     "20 € en brocante, et regarde le résultat 😍",
     "Tu ponces dans le sens du bois : grain quatre-vingts, puis cent vingt, puis deux cent quarante. Tu dépoussières avec un chiffon humide. Ensuite deux couches d'huile dure, à vingt-quatre heures d'écart, en essuyant le surplus après quinze minutes. Pense au masque, et fais sécher tes chiffons à plat : roulés en boule, ils peuvent s'enflammer.", "A"),
    ("EXporta27", "Un beau portrait avec une simple fenêtre", "photo_facile_demo", "2025-02-05", "photo, lumière",
     "Pas besoin de studio 📸",
     "Tu places la personne à un mètre de la fenêtre, tournée à quarante-cinq degrés. Tu éteins les lampes, sinon les couleurs se mélangent. De l'autre côté, un carton blanc renvoie la lumière et adoucit les ombres. Fais la mise au point sur l'œil le plus proche de toi.", "A"),
    ("EXfilme28", "Régler son téléphone pour filmer", "photo_facile_demo", "2025-04-27", "vidéo, téléphone",
     "Trois réglages que personne ne change 🎥",
     "Passe en quatre K à vingt-quatre images par seconde pour un rendu cinéma. Active la grille et place ton sujet sur une ligne. Et surtout, appuie longuement sur l'écran pour verrouiller l'exposition et la mise au point, sinon la lumière saute pendant le plan. Nettoie ton objectif, c'est bête mais ça change tout.", "A"),
    ("EXaccro29", "Accrocher dans les trois premières secondes", "createur_demo", "2025-06-15", "réseaux sociaux, vidéo",
     "Ta vidéo est bonne mais personne ne reste ? Lis ça 👇",
     "Commence par le résultat, pas par « bonjour ». Trois accroches qui marchent : « arrête de faire ça », « j'ai testé pendant trente jours », et une question à laquelle on a envie de répondre. Mets un sous-titre dès la première image, huit personnes sur dix regardent sans le son.", "A"),
    ("EXbudge30", "Le budget 50/30/20 expliqué simplement", "mon_argent_demo", "2025-01-08", "argent, budget",
     "La méthode qui m'a sortie du découvert 💶",
     "Cinquante pour cent de ton salaire pour les besoins : loyer, courses, factures. Trente pour cent pour les envies. Vingt pour cent pour l'épargne et les dettes. Le jour de la paie, tu vires les vingt pour cent automatiquement, avant de dépenser. Si ton loyer dépasse la moitié, réduis d'abord les envies.", "A"),
    ("EXeparg31", "Combien garder en épargne de précaution ?", "mon_argent_demo", "2025-02-19", "argent, épargne",
     "Avant d'investir, lis ça 🙏",
     "Trois mois de dépenses si tu es salarié, six mois si tu es indépendant. Pas de salaire, de dépenses : si tu dépenses mille cinq cents euros par mois, vise quatre mille cinq cents euros. Tu la laisses sur un livret disponible tout de suite, jamais en bourse. Et tu la reconstitues dès que tu y touches.", "A"),
    ("EXsalai32", "Négocier son salaire sans trembler", "carriere_zen_demo", "2025-03-18", "travail, salaire",
     "Le silence est ton meilleur allié 🤫",
     "Arrive avec trois résultats chiffrés de l'année. Annonce une fourchette dont le bas est déjà ce que tu veux. Ensuite tu te tais, même si c'est gênant. Et si c'est non, demande : quels objectifs, et à quelle date on en reparle ? Tu repars avec un rendez-vous, pas avec un refus.", "A"),
    ("EXnotes33", "Organiser ses notes avec trois dossiers", "productif_demo", "2025-05-06", "organisation, notes, Obsidian",
     "J'ai supprimé 40 dossiers et je retrouve enfin tout 🗂️",
     "Trois dossiers : à trier, projets, références. Tout ce que tu captures va dans « à trier ». Le vendredi, tu vides le dossier en dix minutes. Une note, une idée, et un titre qui est une phrase. Et tu relies les notes entre elles au lieu de les classer.", "A"),
    ("EXpomod34", "Se concentrer quand on procrastine", "productif_demo", "2025-04-23", "travail, concentration",
     "La technique du minuteur, mais bien faite ⏱️",
     "Vingt-cinq minutes de travail, cinq minutes de pause, et après quatre tours, une vraie pause de vingt minutes. Le téléphone reste dans une autre pièce. Avant de lancer le minuteur, tu écris la toute première action, minuscule : ouvrir le fichier. C'est commencer qui est difficile, pas continuer.", "A"),
    ("EXexcel35", "RECHERCHEX remplace RECHERCHEV", "tableur_magique_demo", "2025-02-27", "Excel, travail",
     "Si tu utilises encore RECHERCHEV, regarde jusqu'au bout 📊",
     "RECHERCHEX prend trois choses : ce que tu cherches, la colonne où chercher, la colonne à renvoyer. Elle cherche aussi vers la gauche, et le quatrième argument affiche un texte quand rien n'est trouvé, fini les erreurs N/A. Elle existe dans Excel 2021 et Microsoft 365.", "A"),
    ("EXprompt36", "Bien écrire une demande à une IA", "tableur_magique_demo", "2025-06-08", "IA, travail",
     "Quatre éléments et les réponses changent du tout au tout 🤖",
     "Le rôle : tu es un recruteur. Le contexte : je postule à tel poste. La tâche : relis ma lettre. Et le format : donne-moi cinq points, du plus grave au moins grave. Ajoute un exemple de ce que tu attends. Et vérifie toujours les chiffres et les noms, elle peut inventer.", "A"),
    ("EXangla37", "Progresser en anglais avec le shadowing", "langues_facile_demo", "2025-05-15", "langues, anglais",
     "Quinze minutes par jour, seule dans ta voiture 🚗",
     "Tu choisis un extrait d'une minute avec sa transcription. Tu l'écoutes, puis tu répètes en même temps que la personne, avec une demi-seconde de retard. Tu copies l'intonation, pas seulement les mots. Le même extrait pendant une semaine. Au bout d'un mois, l'accent change vraiment.", "A"),
    ("EXvelo38", "Régler la hauteur de selle de son vélo", "roue_libre_demo", "2025-04-30", "vélo, réglage",
     "Mal aux genoux à vélo ? C'est souvent la selle 🚲",
     "Assis sur la selle, tu poses le talon sur la pédale en bas : la jambe doit être tendue. Quand tu pédales avec l'avant du pied, le genou reste légèrement plié. Douleur devant le genou : la selle est trop basse. Douleur derrière : trop haute. Tu montes de cinq millimètres à la fois.", "A"),
    ("EXchien39", "Apprendre le rappel à son chien", "patte_douce_demo", "2025-03-26", "chien, éducation",
     "Il revient à chaque fois, même devant un pigeon 🐶",
     "Tu commences à la maison, sans distraction. Tu dis « ici » une seule fois et tu recules : il te suit, tu donnes une friandise de grande valeur, comme du fromage. Ensuite dehors avec une longe de dix mètres. Ne le gronde jamais quand il revient, même après dix minutes : il apprendrait à ne plus revenir.", "A"),
    ("EXpeau40", "Une routine de peau en trois gestes", "peau_simple_demo", "2025-06-25", "beauté, peau",
     "Arrête d'acheter douze produits 🧴",
     "Le matin : une crème solaire indice cinquante, même en hiver. Le soir : un nettoyant doux et une crème hydratante. Le rétinol, deux soirs par semaine pour commencer, jamais enceinte, et toujours avec une protection solaire le lendemain. Attends six semaines avant de juger.", "A"),
]

# Une seule note qui regroupe plusieurs réels.
TRIPS = [
    ("EXporto41", "Porto en un week-end",
     "Traverse le pont Dom-Luís par le haut au coucher du soleil. Goûte une francesinha à midi, pas le soir. Les caves de porto se visitent côté Gaia."),
    ("EXnaple42", "Naples et ses pizzas",
     "La pizza se mange pliée, au comptoir, pour moins de cinq euros. Descends dans Naples souterraine le matin. Le train pour Pompéi part de la gare Garibaldi."),
    ("EXsevil43", "Séville quand il fait quarante degrés",
     "Visite l'Alcázar à l'ouverture, fais la sieste de quatorze à dix-huit heures, et sors le soir à Triana pour le flamenco. L'eau fraîche des fontaines est potable."),
]

NOTE_WITHOUT_LINK = ("Idées à tourner", "Montrer mon bureau avant et après.\nFaire une série sur les erreurs de débutant en poterie.")


def link(code):
    return f"https://www.instagram.com/reel/{code}/"


def body(caption, transcript):
    return f"## Légende\n{caption}\n\n## Transcription\n{transcript}\n"


def write(folder, path, text):
    path = os.path.join(folder, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as file:
        file.write(text)


def export(folder):
    for code, title, author, date, tags, caption, transcript, kind in REELS:
        if kind == "A":  # propriétés Obsidian, puis légende et transcription
            listed = "".join(f"\n  - {tag.strip()}" for tag in tags.split(","))
            head = f"---\ntitle: \"{title}\"\nauteur: \"@{author}\"\ndate: {date}\ntags:{listed}\nurl: {link(code)}?igsh=ZXhlbXBsZQ==\n---\n\n"
            write(folder, f"{title.replace('/', '-').replace('?', '').replace(':', ' -').strip()}.md", head + f"# {title}\n\n" + body(caption, transcript))
        elif kind == "B":  # aucune propriété, lien dans le texte
            write(folder, f"Sport/{title.replace(':', ' -')}.md", f"# {title}\n\n🔗 [Voir le réel]({link(code)}) par [[{author}]]\n\n{caption}\n\n> {transcript}\n")
        else:  # fichier nommé par son code, propriétés minimales
            write(folder, f"Jardin/{code}.md", f"---\nsource: {link(code)}\naccount: {author}\nlikes: 1234\n---\n{caption}\n\n{transcript}\n")
    trips = "\n".join(f"## {title}\n{link(code)}\n{text}\n" for code, title, text in TRIPS)
    write(folder, "Voyages/Week-ends.md", f"# Week-ends à faire\n\n{trips}")
    write(folder, f"{NOTE_WITHOUT_LINK[0]}.md", NOTE_WITHOUT_LINK[1] + "\n")
    write(folder, "Index.md", "".join(f"- [{reel[1]}]({link(reel[0])})\n" for reel in REELS))
    write(folder, ".obsidian/app.json", "{}\n")
    write(folder, ".trash/Ancienne note.md", "# Ancienne note\nÀ ne pas lire.\n")
    write(folder, "miniatures/image.png", "ceci n'est pas une note\n")


if __name__ == "__main__":
    export(sys.argv[1])
    print(sum(len(files) for _, _, files in os.walk(sys.argv[1])), "fichiers dans", sys.argv[1])
