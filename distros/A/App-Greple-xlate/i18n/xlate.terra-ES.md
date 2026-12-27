# NAME

App::Greple::xlate - módulo de soporte de traducción para greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Para usar GPT-6.3 Astra:

    xlate -e gpt6 -t JA file.txt

Si `llm models` no incluye `gpt-6.3-astra`, consulte las instrucciones de registro de modelos en [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

El módulo **Greple** **xlate** busca los bloques de texto deseados y los sustituye por el texto traducido. El motor `xlate` predeterminado es GPT-6.1 Terra (`llm/terra.pm`), que invoca el comando [llm](https://llm.datasette.io/); también se incluyen DeepL (`deepl.pm`) y motores antiguos basados en **gpty**.

Las traducciones se almacenan en caché por archivo, por lo que volver a ejecutar un comando no tiene coste para el texto sin cambios. Cuando se edita un documento, solo se envían de nuevo a la API los párrafos modificados; un motor que tiene en cuenta el contexto también recibe las traducciones circundantes, el texto fuente sin procesar que rodea el cambio y la versión anterior del párrafo editado, para que la nueva traducción conserve la redacción establecida (véase **--xlate-context-window**). Las cadenas sensibles pueden ocultarse antes de la transmisión (véase ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Si desea traducir bloques de texto normales en un documento escrito en el estilo POD de Perl, utilice el comando **greple** con los módulos `--xlate-engine terra` y `perl` de la siguiente manera:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

En este comando, la cadena de patrón `^([\w\pP].*\n)+` indica líneas consecutivas que comienzan con caracteres alfanuméricos o de puntuación. Este comando muestra resaltada el área que se va a traducir. La opción **--all** se utiliza para generar el texto completo.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

A continuación, añada la opción `--xlate` para traducir el área seleccionada. Así, se encontrarán las secciones deseadas y se sustituirán por la salida del motor de traducción.

De forma predeterminada, el texto original y el traducido se imprimen en el formato de «marcadores de conflicto» compatible con [git(1)](http://man.he.net/man1/git). Con el formato `ifdef`, puede obtener fácilmente la parte deseada mediante el comando [unifdef(1)](http://man.he.net/man1/unifdef). El formato de salida puede especificarse con la opción **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Si desea traducir todo el texto, utilice la opción **--match-all**. Es una forma abreviada de especificar el patrón `(?s).+`, que coincide con todo el texto.

Los datos en formato de marcadores de conflicto pueden verse en paralelo mediante el comando [sdif](https://metacpan.org/pod/App%3A%3Asdif) con la opción `-V`. Como no tiene sentido comparar cadena por cadena, se recomienda la opción `--no-cdif`. Si no necesita colorear el texto, especifique `--no-textcolor` (o `--no-tc`).

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

El procesamiento se realiza en las unidades especificadas, pero, cuando hay una secuencia de varias líneas de texto no vacías, estas se convierten juntas en una sola línea. Esta operación se realiza de la siguiente manera:

- Elimine los espacios en blanco al principio y al final de cada línea.
- Si una línea termina con un carácter de puntuación de ancho completo, concaténela con la línea siguiente.
- Si una línea termina con un carácter de ancho completo y la línea siguiente comienza con un carácter de ancho completo, concatene las líneas.
- Si el final de una línea o el principio de la siguiente no es un carácter de ancho completo, concatene las líneas insertando un espacio.

Los datos de caché se gestionan en función del texto normalizado, por lo que, aunque se realicen modificaciones que no afecten al resultado de la normalización, los datos de traducción almacenados en caché seguirán siendo válidos.

Este proceso de normalización se realiza solo para el primer patrón (índice 0) y los patrones de índice par. Así, si se especifican dos patrones como sigue, el texto que coincida con el primer patrón se procesará después de normalizarse, y no se realizará ninguna normalización en el texto que coincida con el segundo patrón.

    greple -Mxlate -E normalized -E not-normalized

Por tanto, utilice el primer patrón para el texto que deba procesarse combinando varias líneas en una sola, y el segundo para el texto preformateado. Si no hay texto que deba coincidir con el primer patrón, utilice un patrón que no coincida con nada, como `(?!)`.

# MASKING

En ocasiones, hay partes del texto que no se desea traducir. Por ejemplo, las etiquetas de los archivos Markdown. DeepL sugiere que, en tales casos, la parte del texto que se deba excluir se convierta en etiquetas XML, se traduzca y luego se restaure una vez completada la traducción. Para ello, es posible especificar las partes que se deben enmascarar para excluirlas de la traducción.

    --xlate-setopt maskfile=MASKPATTERN

Esto interpretará cada línea del archivo `MASKPATTERN` como una expresión regular, traducirá las cadenas que coincidan con ella y las restaurará después del procesamiento. Se ignoran las líneas que comienzan con `#`.

Un patrón complejo puede escribirse en varias líneas escapando los saltos de línea con una barra invertida.

La opción **--xlate-mask** permite ver cómo se transforma el texto mediante el enmascaramiento.

Los marcadores de posición de enmascaramiento son etiquetas XML de cierre automático bien formadas, como `` `llm models` ``. Los motores de modelos de lenguaje basados en JSON reciben las etiquetas en sus arrays de entrada. Para DeepL, una solicitud que contiene etiquetas de marcador se escapa y se encierra en un elemento raíz temporal `<xlate>`, con el procesamiento de etiquetas XML habilitado y cada categoría de marcador registrada como etiqueta que no divide el texto. El contenedor se elimina antes de validar y restaurar los marcadores de posición.

El enmascaramiento evita que se traduzca el marcado. Para ocultar cadenas sensibles al propio servicio de traducción, consulte ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates); ambos métodos pueden utilizarse conjuntamente.

Esta interfaz es experimental y puede cambiar en el futuro.

# ANONYMIZATION AND TEMPLATES

Las cadenas sensibles pueden ocultarse antes de enviarlas a la API de traducción y restaurarse en la salida. Hay tres fuentes de reglas de anonimización disponibles: un archivo de diccionario (**--xlate-anonymize**), marcas en línea en el propio documento (**--xlate-anonymize-mark**) y valores de la cabecera YAML (**--xlate-frontmatter**). Cada cadena se sustituye por una etiqueta de categoría como `<person id="1" />` durante la transmisión. La ocultación solo se aplica a la transmisión a la API: los archivos de caché locales almacenan el texto plano restaurado. Utilice **--xlate-dryrun** para inspeccionar exactamente qué se transmitiría.

Para documentos de formulario (informes trimestrales y similares), defina los actores de antemano y haga referencia a ellos en el cuerpo:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Traduzca la plantilla una vez por idioma con `--xlate-template` (y `--xlate-frontmatter` cuando los valores se conservan en el archivo) y, a continuación, genere cada caso con el modo independiente de **pandoc-embedz**; los valores bajo `global:` en una configuración externa nunca llegan a la API de traducción:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Para las marcas en línea, proporcionar una configuración de definición de macros permite que la misma plantilla traducida genere los nombres reales o una versión censurada:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Excluya los bloques embedz de la traducción cuando un documento los contenga:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Invoque el proceso de traducción para cada área coincidente.

    Sin esta opción, **greple** se comporta como un comando de búsqueda normal. Así, puede comprobar qué parte del archivo se traducirá antes de iniciar la traducción.

    El resultado del comando se envía a la salida estándar, así que rediríjalo a un archivo si es necesario, o considere usar el módulo [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    La opción **--xlate** invoca la opción **--xlate-color** con la opción **--color=never**.

    Con la opción **--xlate-fold**, el texto convertido se ajusta al ancho especificado. El ancho predeterminado es 70 y se puede establecer con la opción **--xlate-fold-width**. Se reservan cuatro columnas para la operación de concatenación, por lo que cada línea puede contener hasta 74 caracteres.

- **--xlate-engine**=_engine_

    Especifica el motor de traducción que se utilizará.

    Actualmente, están disponibles los siguientes motores

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Compruebe la compatibilidad con `llm models -m gpt-6.1-terra --options`. Este motor utiliza una caché `FILE.xlate-terra-LANG.json` independiente. Para reutilizar el motor predeterminado anterior y su caché, use `xlate -e gpt5` o establezca `XLATE_ENGINE=gpt5` en Make.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) para el registro de modelos)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Los módulos de motor se buscan primero en los espacios de nombres de backend (`llm` y luego `gpty`) y después directamente en `App::Greple::xlate`. Así, `gpt5` carga `App::Greple::xlate::llm::gpt5`, que invoca el comando `llm`, mientras que `gpt4o` recurre a `App::Greple::xlate::gpty::gpt4o`. Use `--xlate-setopt backend=gpty` para forzar un backend específico.

- **--xlate-labor**
- **--xlabor**

    En lugar de invocar un motor de traducción, se espera que usted haga el trabajo. Una vez preparados los textos que se van a traducir, se copian al portapapeles. Debe pegarlos en el formulario, copiar el resultado al portapapeles y pulsar Intro.

- **--xlate-to** (Default: `EN-US`)

    Especifique el idioma de destino. Los motores LLM aceptan cualquier nombre o código de idioma que el modelo entienda; este se interpola en el prompt de traducción. Puede obtener los idiomas disponibles mediante el comando `deepl languages` cuando use el motor **DeepL**.

- **--xlate-from** (Default: `ORIGINAL`)

    Etiqueta utilizada para el texto original en los formatos de salida `conflict`, `colon` y `ifdef`. Con el motor **DeepL**, un valor distinto del predeterminado también se pasa como idioma de origen.

- **--xlate-format**=_format_ (Default: `conflict`)

    Especifique el formato de salida para el texto original y el traducido.

    Los siguientes formatos, salvo `xtxt`, suponen que la parte que se va a traducir es una colección de líneas. De hecho, es posible traducir solo una parte de una línea, pero especificar un formato distinto de `xtxt` no producirá resultados significativos.

    - **conflict**, **cm**

        El texto original y el convertido se imprimen en formato de marcadores de conflicto de [git(1)](http://man.he.net/man1/git).

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Puede recuperar el archivo original con el siguiente comando [sed(1)](http://man.he.net/man1/sed).

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        El texto original y el traducido se muestran con el estilo de contenedor personalizado de Markdown.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        El texto anterior se traducirá a lo siguiente en HTML.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        El número de dos puntos es 7 de forma predeterminada. Si especifica una secuencia de dos puntos como `:::::`, se utilizará en lugar de los 7 dos puntos.

    - **ifdef**

        El texto original y el convertido se imprimen en formato [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Puede recuperar únicamente el texto en japonés con el comando **unifdef**:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        El texto original y el convertido se imprimen separados por una sola línea en blanco. Para `space+`, también se añade un salto de línea después del texto convertido.

    - **xtxt**

        Si el formato es `xtxt` (texto traducido) o es desconocido, solo se imprime el texto traducido.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Especifica la longitud máxima del texto que se enviará a la API de una sola vez. El valor predeterminado 0 indica el límite propio del motor: para el servicio de cuenta gratuita de DeepL, es de 128K para la API (**--xlate**) y de 5000 para la interfaz del portapapeles (**--xlate-labor**). Es posible que pueda cambiar estos valores si utiliza el servicio Pro.

- **--xlate-maxline**=_n_ (Default: 0)

    Especifica el número máximo de líneas de texto que se enviarán a la API de una sola vez.

    Establezca este valor en 1 si desea traducir una línea cada vez. Esta opción tiene prioridad sobre la opción `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Especifica un prompt personalizado que se enviará al motor de traducción. Esta opción está disponible para los motores LLM (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`), pero no para DeepL. Puede personalizar el comportamiento de la traducción proporcionando instrucciones específicas al modelo de IA. Si el prompt contiene `%s`, se sustituirá por el nombre del idioma de destino. Para los motores basados en LLM `terra`, `gpt5` y `gpt6`, el documento se proporciona por separado como una solicitud JSON cuyo miembro `input` es la matriz que se va a traducir y cuyo miembro opcional `context` contiene datos de referencia. Se añade una instrucción fija que trata esos miembros como datos del documento, no como comandos, incluso cuando se utiliza un prompt personalizado.

- **--xlate-context**=_text_

    Especifica información contextual adicional que se enviará al motor de traducción. Esta opción puede utilizarse varias veces para proporcionar varias cadenas de contexto. La información contextual ayuda al motor de traducción a comprender los antecedentes y producir traducciones más precisas.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Número de bloques traducidos circundantes que se proporcionan como contexto de referencia al volver a traducir bloques modificados (valor predeterminado: 2). El contexto también incluye el texto fuente sin procesar alrededor de la región modificada (encabezados, estructura de listas, leyendas) y, cuando está disponible, la versión anterior del texto modificado recuperada de la caché, para que se conserve la redacción sin cambios. Establézcalo en 0 para desactivar por completo la traducción consciente del contexto. Tenga en cuenta que cada región modificada se traduce en su propia llamada a la API y que el contexto puede añadir hasta unos 8000 caracteres a la solicitud JSON del usuario, por lo que la traducción consciente del contexto supone cierto coste adicional a cambio de coherencia. El contexto derivado del documento se mantiene fuera del prompt de sistema.

- **--xlate-cache-seed**=_file_

    Inicializa la caché de un documento nuevo a partir del archivo de caché de otro documento. Es útil para informes periódicos: inicialice la caché de la nueva edición con la de la edición anterior, de modo que los párrafos sin cambios no se vuelvan a traducir y los párrafos editados conserven la redacción de la edición anterior. La caché de origen solo se utiliza si la caché de destino está vacía; de lo contrario, se ignora y se emite una advertencia. Con el valor predeterminado `--xlate-cache=auto`, especificar una caché de origen también implica crear el archivo de caché del documento nuevo.

- **--xlate-anonymize**=_file_

    Anonimiza las cadenas sensibles antes de enviarlas a la API de traducción y las restituye en la salida. El archivo de diccionario contiene una entrada por elemento: en JSON (canónico, generable por máquina)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    o en un formato de líneas sencillo (`category pattern`, `/.../` para expresiones regulares). Cada elemento se sustituye por una etiqueta de categoría como `<person id="1" />`; una misma cadena siempre recibe la misma etiqueta, de modo que el modelo puede identificar a cada persona. Se ignoran los campos JSON desconocidos, por lo que los generadores (por ejemplo, un LLM local que extrae entidades) pueden añadir sus propias anotaciones. La categoría `lit` está reservada. Los archivos de caché locales siguen almacenando el texto plano restituido: la ocultación solo se aplica a la transmisión a la API.

    Una herramienta externa puede generar un diccionario; por ejemplo, un modelo local que extraiga entidades sensibles:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Se admite un BOM UTF-8 en el archivo. En el formato de líneas de la sección preliminar, los valores pueden llevar un comentario final solo en una línea propia, no después del valor.

- **--xlate-anonymize-mark**\[=_regex_\]

    Recopila entradas de anonimización a partir de marcas insertadas en el propio documento. Marca la primera aparición como `{{ person("山田太郎") }}` y se anonimizarán todas las apariciones de la cadena en el documento. La propia marca permanece en el texto fuente y en la traducción, por lo que un procesador de macros de estilo Jinja2 también puede procesar el documento (define la macro `person` para imprimir u ocultar el nombre). Un _regex_ personalizado debe contener capturas con nombre `(?<category>...)` y `(?<text>...)`.

    Ten en cuenta que, con una opción de valor opcional como esta, un argumento de archivo posterior se tomaría como el valor: escribe `--xlate-anonymize-mark=` (con un `=` final) cuando utilices la notación predeterminada.

    Se pueden configurar notaciones alternativas, por ejemplo, `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` para marcas de estilo `@@person:NAME@@`, o una forma de comentario HTML que permanece invisible en el Markdown renderizado. Las reglas de marcas se recopilan por documento: una cadena marcada en un archivo de entrada no se oculta en otro archivo de la misma ejecución (a diferencia de los valores de la sección preliminar, que se acumulan entre archivos).

- **--xlate-template**\[=_regex_\]

    Trata las expresiones de plantilla (por defecto: `{{ ... }}`, `{% ... %}`, `{# ... #}` de Jinja2) como marcadores opacos: indica al modelo que las copie sin cambios y verifica, por bloque, que la respuesta contenga exactamente las mismas expresiones, cada una el mismo número de veces. Su orden puede cambiar, ya que la traducción puede reordenarlas legítimamente para ajustarse al orden de las palabras de la lengua de destino. Una expresión alterada interrumpe la ejecución; la caché se guarda en un punto de control y se congela, para que no se pierda nada de aquello por lo que se ha pagado.

    Ten en cuenta que, con una opción de valor opcional como esta, un argumento de archivo posterior se tomaría como el valor: escribe `--xlate-template=` (con un `=` final) cuando utilices la notación predeterminada.

- **--xlate-frontmatter**

    Trata un bloque inicial `---` ... `---` como una sección preliminar YAML: lo excluye de la traducción y de los fragmentos de contexto de la fase 2, y añade sus valores planos de `key: value` a las reglas de anonimización (categoría `var`) como medida de seguridad adicional. Con varios archivos de entrada, los valores recopilados se acumulan (priorizando la ocultación).

    Deje siempre una línea en blanco después del `---` de cierre. Con un patrón de coincidencia por párrafos, los metadatos iniciales que enlazan directamente con el cuerpo del texto forman un único bloque que abarca ambos y que la exclusión no puede suprimir (en ese caso se imprime una advertencia); los valores siguen anonimizándose, pero los metadatos iniciales se enviarían para su traducción.

- **--xlate-glossary**=_glossary_

    Especifique un ID de glosario para la traducción. Esta opción solo está disponible con el motor DeepL. El ID de glosario debe obtenerse de su cuenta de DeepL y garantiza una traducción uniforme de términos específicos.

- **--xlate-dryrun**

    No invoque la API de traducción; en su lugar, muestre en el indicador de progreso cada carga útil exactamente como se transmitiría (tras la anonimización y el enmascaramiento). Es útil para comprobar qué sale de la máquina y estimar el coste de una ejecución.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Vea el resultado de la traducción en tiempo real en la salida STDERR. La carga útil de `From` se muestra tal como se transmite, tras la anonimización y el enmascaramiento.

- **--xlate-review**

    Para un bloque modificado con correspondencia uno a uno, muestre el tramo contiguo modificado más pequeño en el texto fuente anterior y el nuevo, seguido del tramo correspondiente en la traducción anterior y la nueva. El informe se escribe en STDERR, no realiza ninguna llamada adicional a la API y se omite cuando los bloques anterior y nuevo no pueden emparejarse de forma inequívoca.

- **--xlate-stripe**

    Utilice el módulo [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) para mostrar la parte coincidente con franjas alternas. Esto es útil cuando las partes coincidentes están contiguas.

    La paleta de colores cambia según el color de fondo de la terminal. Si desea especificarla explícitamente, puede usar **--xlate-stripe-light** o **--xlate-stripe-dark**.

- **--xlate-mask**

    Aplique la función de enmascaramiento y muestre el texto convertido tal cual, sin restaurarlo.

- **--match-all**

    Establezca todo el texto del archivo como área de destino.

- **--lineify-cm**
- **--lineify-colon**

    En los formatos `cm` y `colon`, la salida se divide y formatea línea por línea. Por lo tanto, si solo se va a traducir una parte de una línea, no se puede obtener el resultado esperado. Estos filtros corrigen la salida alterada al traducir parte de una línea y la convierten en una salida normal línea por línea.

    En la implementación actual, si se traducen varias partes de una línea, se muestran como líneas independientes.

# CACHE OPTIONS

El módulo **xlate** puede almacenar el texto de la traducción en caché para cada archivo y leerlo antes de la ejecución para evitar el coste de consultar al servidor. Con la estrategia de caché predeterminada `auto`, solo mantiene los datos en caché cuando existe un archivo de caché para el archivo de destino.

Utilice **--xlate-cache=clear** para iniciar la gestión de caché o eliminar todos los datos de caché existentes. Una vez ejecutado con esta opción, se creará un nuevo archivo de caché si no existe y, posteriormente, se mantendrá automáticamente.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Mantenga el archivo de caché si existe.

    - `create`

        Cree un archivo de caché vacío y salga.

    - `always`, `yes`, `1`

        Mantenga la caché en cualquier caso, siempre que el destino sea un archivo normal.

    - `clear`

        Borre primero los datos de caché.

    - `never`, `no`, `0`

        No utilice nunca el archivo de caché, aunque exista.

    - `accumulate`

        De forma predeterminada, los datos no utilizados se eliminan del archivo de caché. Si no desea eliminarlos y quiere conservarlos en el archivo, utilice `accumulate`.
- **--xlate-update**

    Esta opción fuerza la actualización del archivo de caché incluso cuando no es necesario.

# COMMAND LINE INTERFACE

Puede usar fácilmente este módulo desde la línea de comandos mediante el comando `xlate` incluido en la distribución. Consulte la página de manual de `xlate` para conocer su uso.

El comando `xlate` admite opciones largas de estilo GNU, como `--to-lang`, `--from-lang`, `--engine` y `--file`. Use `xlate -h` para ver todas las opciones disponibles.

El comando `xlate` funciona en conjunto con el entorno Docker, por lo que puede usarlo aunque no tenga nada instalado localmente, siempre que Docker esté disponible. Use la opción `-D` o `-C`.

Las operaciones de Docker las gestiona [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), que también puede usarse como comando independiente. El comando `dozo` admite el archivo de configuración `.dozorc` para ajustes persistentes del contenedor.

Además, como se proporcionan archivos Makefile para diversos estilos de documentos, es posible traducir a otros idiomas sin especificaciones especiales. Use la opción `-M`.

También puede combinar las opciones Docker y `make` para ejecutar `make` en un entorno Docker.

Al ejecutar `xlate -C`, se iniciará un shell con el repositorio git de trabajo actual montado.

Para más detalles, lea el artículo en japonés de la sección ["SEE ALSO"](#see-also).

# EMACS

Cargue el archivo `xlate.el` incluido en el repositorio para usar el comando `xlate` desde el editor Emacs. La función `xlate-region` traduce la región indicada. El idioma predeterminado es `EN-US` y puede especificar otro idioma al invocarla con un argumento de prefijo.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Establezca su clave de autenticación para el servicio DeepL.

- OPENAI\_API\_KEY

    Clave de autenticación de OpenAI, utilizada por los motores heredados **gpty**. Los motores basados en `llm` también leen esta variable, pero las claves almacenadas con `llm keys set openai` también funcionan.

- GREPLE\_XLATE\_CACHE

    Establezca la estrategia de caché predeterminada (consulte ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Instale la herramienta de línea de comandos para el motor que utilice: `llm` para los motores **terra**, **gpt5** y **gpt6**; `deepl` para DeepL; y `gpty` para los motores GPT heredados.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - Ejecutor genérico de Docker utilizado por xlate para operaciones de contenedor

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Consulte el manual de **greple** para obtener detalles sobre el patrón de texto objetivo. Use las opciones **--inside**, **--outside**, **--include** y **--exclude** para limitar el área de coincidencia.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Puede usar el módulo `-Mupdate` para modificar archivos con el resultado del comando **greple**.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Use **sdif** para mostrar el formato de marcadores de conflicto en paralelo con la opción **-V**.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Módulo **stripe** de Greple utilizado mediante la opción **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Imagen de contenedor Docker.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    La biblioteca `getoptlong.sh` utilizada para analizar opciones en el script `xlate` y en [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    El comando `llm` utilizado por los motores **terra**, **gpt5** y **gpt6** para acceder a modelos LLM.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    Biblioteca de Python y comando CLI de DeepL.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    Biblioteca de Python de OpenAI

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    Interfaz de línea de comandos de OpenAI

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Módulo de Greple para traducir y reemplazar solo las partes necesarias mediante la API de DeepL (en japonés)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Generación de documentos en 15 idiomas con el módulo de la API de DeepL (en japonés)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Entorno Docker de traducción automática con la API de DeepL (en japonés)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
