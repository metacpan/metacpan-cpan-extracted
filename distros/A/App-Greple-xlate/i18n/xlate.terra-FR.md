# NAME

App::Greple::xlate - module de prise en charge de la traduction pour greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Pour utiliser GPT-6.3 Astra :

    xlate -e gpt6 -t JA file.txt

Si `llm models` ne répertorie pas `gpt-6.3-astra`, consultez les instructions d’enregistrement du modèle dans [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

Le module **Greple** **xlate** recherche les blocs de texte souhaités et les remplace par le texte traduit. Le moteur `xlate` par défaut est GPT-6.1 Terra (`llm/terra.pm`), qui appelle la commande [llm](https://llm.datasette.io/) ; DeepL (`deepl.pm`) et les anciens moteurs basés sur **gpty** sont également inclus.

Les traductions sont mises en cache par fichier ; réexécuter une commande ne coûte donc rien pour le texte inchangé. Lorsqu’un document est modifié, seuls les paragraphes modifiés sont renvoyés à l’API ; un moteur tenant compte du contexte reçoit également les traductions environnantes, le texte source brut autour de la modification et la version précédente du paragraphe modifié, afin que la nouvelle traduction conserve la formulation établie (voir **--xlate-context-window**). Les chaînes sensibles peuvent être masquées avant la transmission (voir ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Pour traduire des blocs de texte ordinaires dans un document écrit au format POD de Perl, utilisez la commande **greple** avec les modules `--xlate-engine terra` et `perl` comme suit :

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

Dans cette commande, la chaîne de motif `^([\w\pP].*\n)+` désigne des lignes consécutives commençant par un caractère alphanumérique ou un signe de ponctuation. Cette commande met en évidence la zone à traduire. L’option **--all** permet de produire le texte entier.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Ajoutez ensuite l’option `--xlate` pour traduire la zone sélectionnée. Les sections souhaitées seront alors repérées et remplacées par le résultat du moteur de traduction.

Par défaut, le texte original et sa traduction sont affichés au format « marqueurs de conflit », compatible avec [git(1)](http://man.he.net/man1/git). Avec le format `ifdef`, vous pouvez facilement obtenir la partie souhaitée à l’aide de la commande [unifdef(1)](http://man.he.net/man1/unifdef). Le format de sortie peut être spécifié avec l’option **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Pour traduire le texte entier, utilisez l’option **--match-all**. Il s’agit d’un raccourci permettant de spécifier le motif `(?s).+`, qui correspond au texte entier.

Les données au format marqueurs de conflit peuvent être affichées côte à côte à l’aide de la commande [sdif](https://metacpan.org/pod/App%3A%3Asdif) avec l’option `-V`. Comme une comparaison chaîne par chaîne n’a pas de sens, l’option `--no-cdif` est recommandée. Si vous n’avez pas besoin de colorer le texte, spécifiez `--no-textcolor` (ou `--no-tc`).

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

Le traitement est effectué par unités spécifiées, mais une séquence de plusieurs lignes de texte non vides est convertie en une seule ligne. Cette opération s’effectue comme suit :

- Supprimer les espaces blancs au début et à la fin de chaque ligne.
- Si une ligne se termine par un signe de ponctuation pleine chasse, la concaténer avec la ligne suivante.
- Si une ligne se termine par un caractère pleine chasse et que la ligne suivante commence par un caractère pleine chasse, concaténer les lignes.
- Si le caractère à la fin ou au début d’une ligne n’est pas un caractère pleine chasse, concaténer les lignes en insérant un espace.

Les données du cache sont gérées sur la base du texte normalisé ; ainsi, même si des modifications sans effet sur le résultat de la normalisation sont apportées, les traductions mises en cache restent valides.

Ce processus de normalisation est effectué uniquement pour le premier motif (d’indice 0) et les motifs d’indice pair. Ainsi, si deux motifs sont spécifiés comme suit, le texte correspondant au premier motif sera traité après normalisation, tandis qu’aucune normalisation ne sera effectuée sur le texte correspondant au second motif.

    greple -Mxlate -E normalized -E not-normalized

Utilisez donc le premier motif pour le texte à traiter en combinant plusieurs lignes en une seule, et le second pour le texte préformaté. S’il n’y a aucun texte à faire correspondre au premier motif, utilisez un motif qui ne correspond à rien, comme `(?!)`.

# MASKING

Il arrive que certaines parties du texte ne doivent pas être traduites, par exemple les balises dans les fichiers Markdown. DeepL suggère dans ce cas de convertir les parties à exclure en balises XML, de traduire le texte, puis de les restaurer une fois la traduction terminée. Pour cela, il est possible de spécifier les parties à masquer lors de la traduction.

    --xlate-setopt maskfile=MASKPATTERN

Chaque ligne du fichier `MASKPATTERN` sera interprétée comme une expression régulière, les chaînes correspondantes seront traduites, puis restaurées après le traitement. Les lignes commençant par `#` sont ignorées.

Un motif complexe peut être écrit sur plusieurs lignes en faisant précéder chaque saut de ligne d’une barre oblique inverse.

L’option **--xlate-mask** permet de voir comment le texte est transformé par le masquage.

Les espaces réservés de masquage sont des balises XML autofermantes bien formées, telles que `` `llm models` ``. Les moteurs LLM utilisant JSON reçoivent ces balises dans leurs tableaux d’entrée. Pour DeepL, une requête contenant des balises de marquage est échappée et placée dans une racine temporaire `<xlate>`, avec la gestion des balises XML activée et chaque catégorie de marqueurs enregistrée comme balise non sécante. L’enveloppe est supprimée avant la validation et la restauration des espaces réservés.

Le masquage empêche la traduction du balisage. Pour dissimuler des chaînes sensibles au service de traduction lui-même, voir ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates) ; les deux peuvent être utilisés ensemble.

Cette interface est expérimentale et susceptible de changer à l’avenir.

# ANONYMIZATION AND TEMPLATES

Les chaînes sensibles peuvent être dissimulées avant leur envoi à l’API de traduction et restaurées dans la sortie. Trois sources de règles d’anonymisation sont disponibles : un fichier dictionnaire (**--xlate-anonymize**), des marques en ligne dans le document lui-même (**--xlate-anonymize-mark**) et des valeurs de l’en-tête YAML (**--xlate-frontmatter**). Chaque chaîne est remplacée par une balise de catégorie telle que `<person id="1" />` lors de la transmission. La dissimulation ne concerne que la transmission à l’API : les fichiers de cache locaux stockent le texte en clair restauré. Utilisez **--xlate-dryrun** pour examiner exactement ce qui serait transmis.

Pour les documents types (rapports trimestriels et autres), définissez les acteurs au préalable et référencez-les dans le corps du document :

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Traduisez le modèle une fois par langue avec `--xlate-template` (et `--xlate-frontmatter` lorsque les valeurs sont conservées dans le fichier), puis générez chaque cas avec **pandoc-embedz** en mode autonome : les valeurs sous `global:` dans une configuration externe ne sont jamais envoyées à l’API de traduction :

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Pour les marques en ligne, une configuration définissant des macros permet de générer à partir du même modèle traduit soit les vrais noms, soit une version caviardée :

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Exclure les blocs embedz de la traduction lorsqu’un document en contient :

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Lancer le processus de traduction pour chaque zone correspondante.

    Sans cette option, **greple** se comporte comme une commande de recherche normale. Vous pouvez ainsi vérifier quelle partie du fichier sera traduite avant de lancer le travail proprement dit.

    Le résultat de la commande est envoyé sur la sortie standard ; redirigez-le donc vers un fichier si nécessaire, ou envisagez d’utiliser le module [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    L’option **--xlate** appelle l’option **--xlate-color** avec l’option **--color=never**.

    Avec l’option **--xlate-fold**, le texte converti est replié à la largeur spécifiée. La largeur par défaut est de 70 et peut être définie avec l’option **--xlate-fold-width**. Quatre colonnes sont réservées à l’opération de jonction, de sorte que chaque ligne peut contenir au maximum 74 caractères.

- **--xlate-engine**=_engine_

    Spécifie le moteur de traduction à utiliser.

    Actuellement, les moteurs suivants sont disponibles

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Vérifiez la prise en charge avec `llm models -m gpt-6.1-terra --options`. Ce moteur utilise un cache `FILE.xlate-terra-LANG.json` distinct. Pour réutiliser l’ancien moteur par défaut et son cache, utilisez `xlate -e gpt5` ou définissez `XLATE_ENGINE=gpt5` dans Make.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) pour l’enregistrement du modèle)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Les modules de moteur sont recherchés d’abord dans les espaces de noms des backends (`llm`, puis `gpty`), puis directement sous `App::Greple::xlate`. Ainsi, `gpt5` charge `App::Greple::xlate::llm::gpt5`, qui appelle la commande `llm`, tandis que `gpt4o` se replie sur `App::Greple::xlate::gpty::gpt4o`. Utilisez `--xlate-setopt backend=gpty` pour imposer un backend précis.

- **--xlate-labor**
- **--xlabor**

    Au lieu d’appeler un moteur de traduction, vous devez effectuer le travail vous-même. Après préparation, les textes à traduire sont copiés dans le presse-papiers. Vous devez les coller dans le formulaire, copier le résultat dans le presse-papiers et appuyer sur Entrée.

- **--xlate-to** (Default: `EN-US`)

    Spécifie la langue cible. Les moteurs LLM acceptent tout nom ou code de langue compris par le modèle ; il est interpolé dans le prompt de traduction. Vous pouvez obtenir les langues disponibles avec la commande `deepl languages` lorsque vous utilisez le moteur **DeepL**.

- **--xlate-from** (Default: `ORIGINAL`)

    Étiquette utilisée pour le texte original dans les formats de sortie `conflict`, `colon` et `ifdef`. Avec le moteur **DeepL**, une valeur autre que celle par défaut est également transmise comme langue source.

- **--xlate-format**=_format_ (Default: `conflict`)

    Spécifie le format de sortie du texte original et du texte traduit.

    Les formats suivants, autres que `xtxt`, supposent que la partie à traduire est un ensemble de lignes. En réalité, il est possible de ne traduire qu’une partie d’une ligne, mais la sélection d’un format autre que `xtxt` ne produira pas de résultats significatifs.

    - **conflict**, **cm**

        Le texte original et le texte converti sont affichés au format des marqueurs de conflit de [git(1)](http://man.he.net/man1/git).

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Vous pouvez récupérer le fichier original à l’aide de la commande [sed(1)](http://man.he.net/man1/sed) suivante.

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Le texte original et le texte traduit sont affichés dans le style des conteneurs personnalisés Markdown.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Le texte ci-dessus sera traduit comme suit en HTML.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Le nombre de deux-points est de 7 par défaut. Si vous spécifiez une séquence de deux-points telle que `:::::`, elle est utilisée à la place des 7 deux-points.

    - **ifdef**

        Le texte original et le texte converti sont affichés au format [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Vous pouvez récupérer uniquement le texte japonais à l’aide de la commande **unifdef** :

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Le texte original et le texte converti sont affichés séparés par une seule ligne vide. Pour `space+`, un saut de ligne est également ajouté après le texte converti.

    - **xtxt**

        Si le format est `xtxt` (texte traduit) ou inconnu, seul le texte traduit est affiché.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Spécifie la longueur maximale du texte à envoyer à l'API en une fois. La valeur par défaut 0 correspond à la limite propre au moteur : pour le service DeepL gratuit, elle est de 128 K pour l'API (**--xlate**) et de 5 000 pour l'interface du presse-papiers (**--xlate-labor**). Vous pouvez éventuellement modifier ces valeurs si vous utilisez le service Pro.

- **--xlate-maxline**=_n_ (Default: 0)

    Spécifie le nombre maximal de lignes de texte à envoyer à l'API en une fois.

    Définissez cette valeur à 1 si vous souhaitez traduire une ligne à la fois. Cette option est prioritaire sur l'option `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Spécifie une invite personnalisée à envoyer au moteur de traduction. Cette option est disponible pour les moteurs LLM (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`), mais pas pour DeepL. Vous pouvez personnaliser le comportement de traduction en fournissant des instructions spécifiques au modèle d'IA. Si l'invite contient `%s`, celui-ci sera remplacé par le nom de la langue cible. Pour les moteurs `terra`, `gpt5` et `gpt6` basés sur un LLM, le document est fourni séparément sous forme d'une requête JSON dont le membre `input` est le tableau à traduire et dont le membre facultatif `context` contient des données de référence. Une instruction fixe indiquant de traiter ces membres comme des données documentaires et non comme des commandes est ajoutée, même lorsqu'une invite personnalisée est utilisée.

- **--xlate-context**=_text_

    Spécifie des informations contextuelles supplémentaires à envoyer au moteur de traduction. Cette option peut être utilisée plusieurs fois pour fournir plusieurs chaînes de contexte. Ces informations aident le moteur de traduction à comprendre le contexte et à produire des traductions plus précises.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Nombre de blocs traduits environnants transmis comme contexte de référence lors de la retraduction de blocs modifiés (2 par défaut). Le contexte comprend également le texte source brut autour de la zone modifiée (titres, structure des listes, légendes) et, lorsqu'elle est disponible, la version précédente du texte modifié récupérée dans le cache, afin de préserver les formulations inchangées. Définissez cette valeur à 0 pour désactiver entièrement la traduction contextuelle. Chaque zone modifiée est traduite dans son propre appel API et le contexte peut ajouter jusqu'à environ 8 000 caractères à la requête utilisateur JSON : la traduction contextuelle entraîne donc un coût supplémentaire en échange d'une meilleure cohérence. Le contexte issu du document n'est pas inclus dans l'invite système.

- **--xlate-cache-seed**=_file_

    Initialise le cache d'un nouveau document à partir du fichier de cache d'un autre document. Utile pour les rapports périodiques : initialisez le cache du nouveau numéro avec celui du numéro précédent afin que les paragraphes inchangés ne soient pas retraduits et que les paragraphes modifiés conservent les formulations du numéro précédent. Le cache source n'est utilisé que lorsque le cache cible est vide ; sinon, il est ignoré et un avertissement est émis. Avec `--xlate-cache=auto` par défaut, la spécification d'un cache source implique également la création du fichier de cache du nouveau document.

- **--xlate-anonymize**=_file_

    Anonymise les chaînes sensibles avant leur envoi à l’API de traduction et les rétablit dans la sortie. Le fichier de dictionnaire contient une entrée par élément : au format JSON (canonique, générable automatiquement)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    ou dans un format simple à raison d’une entrée par ligne (`category pattern`, `/.../` pour les expressions régulières). Chaque élément est remplacé par une balise de catégorie telle que `<person id="1" />` ; une même chaîne reçoit toujours la même balise, ce qui permet au modèle de distinguer les personnes. Les champs JSON inconnus sont ignorés, ce qui permet aux générateurs (par exemple un LLM local extrayant des entités) d’ajouter leurs propres annotations. La catégorie `lit` est réservée. Les fichiers de cache locaux stockent toujours le texte en clair rétabli : la dissimulation ne concerne que la transmission à l’API.

    Un dictionnaire peut être généré par un outil externe, par exemple un modèle local extrayant les entités sensibles :

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Un BOM UTF-8 dans le fichier est toléré. Dans le format de front matter à raison d’une entrée par ligne, les valeurs peuvent être suivies d’un commentaire uniquement sur une ligne distincte, et non après la valeur.

- **--xlate-anonymize-mark**\[=_regex_\]

    Collecte les entrées d’anonymisation à partir de marques intégrées au document lui-même. Marquez la première occurrence avec une notation telle que `{{ person("山田太郎") }}` et toutes les occurrences de la chaîne dans le document seront anonymisées. La marque elle-même reste dans la source et dans la traduction, de sorte qu’un document peut également être traité par un processeur de macros de type Jinja2 (définissez la macro `person` pour afficher ou masquer le nom). Un _regex_ personnalisé doit contenir les captures nommées `(?<category>...)` et `(?<text>...)`.

    Notez qu’avec une option à valeur facultative comme celle-ci, un argument de fichier placé juste après serait considéré comme la valeur : écrivez `--xlate-anonymize-mark=` (avec un `=` final) pour utiliser la notation par défaut.

    D’autres notations peuvent être configurées, par exemple `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` pour des marques de type `@@person:NAME@@`, ou une forme de commentaire HTML qui reste invisible dans le rendu Markdown. Les règles de marquage sont collectées par document : une chaîne marquée dans un fichier d’entrée n’est pas dissimulée dans un autre fichier du même traitement (contrairement aux valeurs du front matter, qui s’accumulent entre les fichiers).

- **--xlate-template**\[=_regex_\]

    Traite les expressions de modèle (par défaut : `{{ ... }}`, `{% ... %}`, `{# ... #}` de Jinja2) comme des espaces réservés opaques : demande au modèle de les copier sans modification et vérifie, pour chaque bloc, que la réponse contient exactement les mêmes expressions, chacune le même nombre de fois. Leur ordre peut changer, car la traduction les réordonne légitimement pour respecter l’ordre des mots de la langue cible. Une expression altérée interrompt le traitement ; un point de contrôle du cache est enregistré et le cache est figé, afin que rien de ce qui a été payé ne soit perdu.

    Notez qu’avec une option à valeur facultative comme celle-ci, un argument de fichier placé juste après serait considéré comme la valeur : écrivez `--xlate-template=` (avec un `=` final) pour utiliser la notation par défaut.

- **--xlate-frontmatter**

    Traite un bloc `---` ... `---` placé en début de document comme un front matter YAML : l’exclut de la traduction et des extraits de contexte de la phase 2, et ajoute ses valeurs `key: value` non imbriquées aux règles d’anonymisation (catégorie `var`) par mesure de sécurité. Avec plusieurs fichiers d’entrée, les valeurs collectées s’accumulent, par précaution afin de privilégier la dissimulation.

    Laissez toujours une ligne vide après le `---` de fermeture. Avec un motif de recherche de type paragraphe, un bloc de métadonnées initiales directement suivi du corps du texte forme un seul bloc à cheval sur les deux, que l’exclusion ne peut pas supprimer (un avertissement est alors affiché) ; les valeurs sont tout de même anonymisées, mais le bloc de métadonnées lui-même serait envoyé pour traduction.

- **--xlate-glossary**=_glossary_

    Spécifiez un identifiant de glossaire à utiliser pour la traduction. Cette option n’est disponible qu’avec le moteur DeepL. L’identifiant de glossaire doit être obtenu depuis votre compte DeepL et garantit une traduction cohérente de termes spécifiques.

- **--xlate-dryrun**

    N’appelez pas l’API de traduction ; affichez plutôt, dans l’indicateur de progression, chaque charge utile exactement telle qu’elle serait transmise (après anonymisation et masquage). Utile pour vérifier ce qui quitte la machine et estimer le coût d’une exécution.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Visualisez le résultat de la traduction en temps réel sur STDERR. La charge utile `From` est affichée telle qu’elle est transmise, après anonymisation et masquage.

- **--xlate-review**

    Pour un bloc modifié correspondant un à un, affichez la plus petite plage contiguë modifiée dans l’ancienne et la nouvelle source, suivie de la plage correspondante dans l’ancienne et la nouvelle traduction. Le rapport est écrit sur STDERR, ne nécessite aucun appel supplémentaire à l’API et est omis lorsque les anciens et nouveaux blocs ne peuvent pas être associés sans ambiguïté.

- **--xlate-stripe**

    Utilisez le module [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) pour afficher les parties correspondantes avec des couleurs alternées. Cela est utile lorsque les parties correspondantes se suivent immédiatement.

    La palette de couleurs change selon la couleur d’arrière-plan du terminal. Pour la spécifier explicitement, vous pouvez utiliser **--xlate-stripe-light** ou **--xlate-stripe-dark**.

- **--xlate-mask**

    Exécutez la fonction de masquage et affichez le texte converti tel quel, sans restauration.

- **--match-all**

    Définissez l’intégralité du texte du fichier comme zone cible.

- **--lineify-cm**
- **--lineify-colon**

    Dans le cas des formats `cm` et `colon`, la sortie est découpée et formatée ligne par ligne. Par conséquent, si seule une partie d’une ligne doit être traduite, le résultat attendu ne peut pas être obtenu. Ces filtres corrigent la sortie altérée par la traduction d’une partie de ligne pour produire une sortie normale ligne par ligne.

    Dans l’implémentation actuelle, si plusieurs parties d’une ligne sont traduites, elles sont produites sur des lignes distinctes.

# CACHE OPTIONS

Le module **xlate** peut stocker le texte des traductions en cache pour chaque fichier et le lire avant l’exécution afin d’éviter le surcoût des requêtes au serveur. Avec la stratégie de cache par défaut `auto`, il ne maintient les données en cache que si le fichier de cache existe pour le fichier cible.

Utilisez **--xlate-cache=clear** pour initialiser la gestion du cache ou nettoyer toutes les données de cache existantes. Après une exécution avec cette option, un fichier de cache sera créé s’il n’existe pas, puis automatiquement maintenu par la suite.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Maintenir le fichier de cache s’il existe.

    - `create`

        Créer un fichier de cache vide et quitter.

    - `always`, `yes`, `1`

        Maintenir le cache dans tous les cas tant que la cible est un fichier ordinaire.

    - `clear`

        Effacer d’abord les données du cache.

    - `never`, `no`, `0`

        Ne jamais utiliser le fichier de cache, même s’il existe.

    - `accumulate`

        Par défaut, les données inutilisées sont supprimées du fichier de cache. Si vous souhaitez les conserver dans le fichier, utilisez `accumulate`.
- **--xlate-update**

    Cette option force la mise à jour du fichier de cache, même si elle n’est pas nécessaire.

# COMMAND LINE INTERFACE

Vous pouvez facilement utiliser ce module depuis la ligne de commande à l’aide de la commande `xlate` incluse dans la distribution. Consultez la page de manuel `xlate` pour son utilisation.

La commande `xlate` prend en charge les options longues de style GNU telles que `--to-lang`, `--from-lang`, `--engine` et `--file`. Utilisez `xlate -h` pour afficher toutes les options disponibles.

La commande `xlate` fonctionne avec l’environnement Docker ; même si rien n’est installé localement, vous pouvez donc l’utiliser dès lors que Docker est disponible. Utilisez l’option `-D` ou `-C`.

Les opérations Docker sont gérées par [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), qui peut également être utilisé comme commande autonome. La commande `dozo` prend en charge le fichier de configuration `.dozorc` pour les paramètres persistants des conteneurs.

De plus, des fichiers makefile étant fournis pour différents styles de documents, la traduction dans d’autres langues est possible sans configuration particulière. Utilisez l’option `-M`.

Vous pouvez également combiner les options Docker et `make` pour exécuter `make` dans un environnement Docker.

L’exécution de `xlate -C` lance un shell dans lequel le dépôt Git du répertoire de travail courant est monté.

Pour plus de détails, consultez l’article en japonais dans la section ["SEE ALSO"](#see-also).

# EMACS

Chargez le fichier `xlate.el` inclus dans le dépôt pour utiliser la commande `xlate` depuis l’éditeur Emacs. La fonction `xlate-region` traduit la région indiquée. La langue par défaut est `EN-US` et vous pouvez spécifier la langue en appelant la fonction avec un argument préfixe.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Définissez votre clé d’authentification pour le service DeepL.

- OPENAI\_API\_KEY

    Clé d’authentification OpenAI, utilisée par les anciens moteurs **gpty**. Les moteurs basés sur `llm` lisent également cette variable, mais les clés enregistrées avec `llm keys set openai` fonctionnent aussi.

- GREPLE\_XLATE\_CACHE

    Définissez la stratégie de cache par défaut (voir ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Installez l’outil en ligne de commande correspondant au moteur utilisé : `llm` pour les moteurs **terra**, **gpt5** et **gpt6**, `deepl` pour DeepL, `gpty` pour les anciens moteurs GPT.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - Outil générique d’exécution Docker utilisé par xlate pour les opérations sur les conteneurs

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Consultez le manuel de **greple** pour plus de détails sur le motif de texte cible. Utilisez les options **--inside**, **--outside**, **--include** et **--exclude** pour limiter la zone de correspondance.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Vous pouvez utiliser le module `-Mupdate` pour modifier des fichiers à partir du résultat de la commande **greple**.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Utilisez **sdif** avec l’option **-V** pour afficher côte à côte le contenu au format avec marqueurs de conflit.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Module Greple **stripe** utilisé avec l’option **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Image de conteneur Docker.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    La bibliothèque `getoptlong.sh` utilisée pour l’analyse des options dans le script `xlate` et [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    La commande `llm` utilisée par les moteurs **terra**, **gpt5** et **gpt6** pour accéder aux modèles LLM.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    Bibliothèque Python et commande CLI DeepL.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    Bibliothèque Python OpenAI

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    Interface en ligne de commande OpenAI

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Module Greple pour traduire et remplacer uniquement les parties nécessaires avec l’API DeepL (en japonais)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Génération de documents en 15 langues avec le module API DeepL (en japonais)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Environnement Docker de traduction automatique avec l’API DeepL (en japonais)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
