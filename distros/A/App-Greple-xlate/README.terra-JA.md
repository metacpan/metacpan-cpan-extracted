# NAME

App::Greple::xlate - greple用翻訳支援モジュール

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

GPT-6.3 Astraを使用するには：

    xlate -e gpt6 -t JA file.txt

`llm models`に`gpt-6.3-astra`が表示されない場合は、[App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6)のモデル登録手順を参照してください。

# VERSION

Version 2.04

# DESCRIPTION

**Greple** **xlate**モジュールは、目的のテキストブロックを見つけて翻訳文に置き換えます。デフォルトの`xlate`エンジンはGPT-6.1 Terra（`llm/terra.pm`）で、[llm](https://llm.datasette.io/)コマンドを呼び出します。DeepL（`deepl.pm`）と従来の**gpty**ベースのエンジンも含まれています。

翻訳はファイルごとにキャッシュされるため、コマンドを再実行しても変更されていないテキストには費用がかかりません。文書を編集した場合、変更された段落だけが再びAPIに送信されます。コンテキストを考慮するエンジンには、周辺の翻訳、変更箇所周辺の翻訳前の原文、編集された段落の以前のバージョンも渡されるため、新しい翻訳でも従来の表現が維持されます（**--xlate-context-window**を参照）。機密文字列は送信前に隠すことができます（["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)を参照）。

Perlのpodスタイルで書かれた文書内の通常のテキストブロックを翻訳するには、次のように**greple**コマンドで`--xlate-engine terra`モジュールと`perl`モジュールを使用します。

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

このコマンドでは、パターン文字列`^([\w\pP].*\n)+`は英数字または句読点で始まる連続した行を意味します。このコマンドは翻訳対象の領域をハイライト表示します。**--all**オプションはテキスト全体を出力するために使用します。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

次に、`--xlate`オプションを追加して選択した領域を翻訳します。すると、目的のセクションが検出され、翻訳エンジンの出力に置き換えられます。

デフォルトでは、原文と翻訳文は[git(1)](http://man.he.net/man1/git)と互換性のある「コンフリクトマーカー」形式で出力されます。`ifdef`形式を使用すると、[unifdef(1)](http://man.he.net/man1/unifdef)コマンドで目的の部分を簡単に取得できます。出力形式は**--xlate-format**オプションで指定できます。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

テキスト全体を翻訳するには、**--match-all**オプションを使用します。これは、テキスト全体にマッチするパターン`(?s).+`を指定するためのショートカットです。

コンフリクトマーカー形式のデータは、[sdif](https://metacpan.org/pod/App%3A%3Asdif)コマンドに`-V`オプションを指定すると並べて表示できます。文字列単位で比較しても意味がないため、`--no-cdif`オプションを推奨します。テキストの色付けが不要な場合は、`--no-textcolor`（または`--no-tc`）を指定してください。

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

処理は指定された単位で行われますが、空でないテキストが複数行続く場合は、まとめて1行に変換されます。この操作は次のように行われます。

- 各行の先頭と末尾の空白を削除します。
- 行が全角の句読点で終わる場合、次の行と連結します。
- 行が全角文字で終わり、次の行が全角文字で始まる場合、両行を連結します。
- 行の末尾または次の行の先頭のいずれかが全角文字でない場合、間に空白文字を挿入して連結します。

キャッシュデータは正規化されたテキストに基づいて管理されるため、正規化の結果に影響しない変更を加えた場合でも、キャッシュされた翻訳データは引き続き有効です。

この正規化処理は、最初（0番目）および偶数番目のパターンに対してのみ実行されます。したがって、次のように2つのパターンを指定すると、最初のパターンに一致するテキストは正規化後に処理され、2番目のパターンに一致するテキストには正規化処理が行われません。

    greple -Mxlate -E normalized -E not-normalized

したがって、複数行を1行に結合して処理するテキストには最初のパターンを、整形済みのテキストには2番目のパターンを使用してください。最初のパターンに一致させるテキストがない場合は、`(?!)`のように何にも一致しないパターンを使用してください。

# MASKING

翻訳したくない部分がテキストに含まれることがあります。例えば、Markdownファイルのタグです。DeepLは、このような場合、除外する部分をXMLタグに変換して翻訳し、翻訳完了後に元に戻すことを推奨しています。これをサポートするため、翻訳からマスクする部分を指定できます。

    --xlate-setopt maskfile=MASKPATTERN

これにより、ファイル`MASKPATTERN`の各行を正規表現として解釈し、それに一致する文字列を変換して、処理後に元に戻します。`#`で始まる行は無視されます。

複雑なパターンは、改行をバックスラッシュでエスケープすることで複数行に記述できます。

マスクによってテキストがどのように変換されるかは、**--xlate-mask**オプションで確認できます。

マスクのプレースホルダーは、`` `llm models` ``のような整形式の自己終了XMLタグです。JSONベースのLLMエンジンには、入力配列内のタグが渡されます。DeepLの場合、マーカータグを含むリクエストはエスケープされ、一時的な`<xlate>`ルートで囲まれます。その際、XMLタグ処理が有効になり、各マーカーカテゴリが非分割タグとして登録されます。ラッパーは、プレースホルダーの検証と復元の前に取り除かれます。

マスクはマークアップが翻訳されるのを防ぎます。機密文字列を翻訳サービス自体から隠すには、["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)を参照してください。両方を併用できます。

このインターフェースは実験的なものであり、将来変更される可能性があります。

# ANONYMIZATION AND TEMPLATES

機密文字列は翻訳APIに送信される前に隠され、出力時に復元できます。匿名化ルールには、辞書ファイル（**--xlate-anonymize**）、文書内のインラインマーク（**--xlate-anonymize-mark**）、YAMLフロントマターの値（**--xlate-frontmatter**）の3つの指定元があります。送信時には各文字列が`<person id="1" />`のようなカテゴリタグに置き換えられます。隠蔽の対象はAPIへの送信のみで、ローカルキャッシュファイルには復元された平文が保存されます。実際に送信される内容を正確に確認するには、**--xlate-dryrun**を使用してください。

定型文書（四半期報告書など）では、登場する主体を最初に定義し、本文で参照します。

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

テンプレートを`--xlate-template`（値をファイルに保存する場合は`--xlate-frontmatter`も）を使って言語ごとに一度翻訳し、各ケースを**pandoc-embedz**のスタンドアロンモードでレンダリングします。外部設定の`global:`以下の値は翻訳APIにまったく送信されません。

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

インラインマークの場合、マクロ定義の設定を指定することで、同じ翻訳済みテンプレートから実名版または匿名化版のどちらでもレンダリングできます。

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

ドキュメントにembedzブロックが含まれている場合は、それらを翻訳対象から除外します。

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    マッチした各領域に対して翻訳処理を実行します。

    このオプションを指定しない場合、**greple**は通常の検索コマンドとして動作します。そのため、実際の翻訳を実行する前に、ファイルのどの部分が翻訳対象になるかを確認できます。

    コマンドの結果は標準出力に出力されるため、必要に応じてファイルにリダイレクトするか、[App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)モジュールの使用を検討してください。

    オプション**--xlate**は、**--xlate-color**オプションを**--color=never**オプションとともに呼び出します。

    **--xlate-fold**オプションを指定すると、変換されたテキストは指定された幅で折り返されます。デフォルトの幅は70で、**--xlate-fold-width**オプションで設定できます。連結処理用に4桁が予約されているため、各行には最大74文字を格納できます。

- **--xlate-engine**=_engine_

    使用する翻訳エンジンを指定します。

    現在、以下のエンジンが利用できます。

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        `llm models -m gpt-6.1-terra --options`でサポート状況を確認してください。このエンジンは別個の`FILE.xlate-terra-LANG.json`キャッシュを使用します。以前のデフォルトエンジンとそのキャッシュを再利用するには、`xlate -e gpt5`を使用するか、Makeで`XLATE_ENGINE=gpt5`を設定してください。

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6)でモデルを登録）
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    エンジンモジュールは、まずバックエンドの名前空間（`llm`、次に`gpty`）で検索され、次に`App::Greple::xlate`の直下で検索されます。そのため、`gpt5`は`llm`コマンドを呼び出す`App::Greple::xlate::llm::gpt5`をロードし、`gpt4o`は`App::Greple::xlate::gpty::gpt4o`にフォールバックします。特定のバックエンドを強制するには`--xlate-setopt backend=gpty`を使用してください。

- **--xlate-labor**
- **--xlabor**

    翻訳エンジンを呼び出す代わりに、ユーザー自身が作業を行います。翻訳対象のテキストが準備されると、クリップボードにコピーされます。それをフォームに貼り付け、結果をクリップボードにコピーして、リターンキーを押してください。

- **--xlate-to** (Default: `EN-US`)

    翻訳先の言語を指定します。LLMエンジンでは、モデルが理解できる任意の言語名またはコードを指定できます。これは翻訳プロンプトに埋め込まれます。**DeepL**エンジンを使用する場合、`deepl languages`コマンドで利用可能な言語を取得できます。

- **--xlate-from** (Default: `ORIGINAL`)

    `conflict`、`colon`、`ifdef`の出力形式で原文に使用されるラベルです。**DeepL**エンジンでは、デフォルト以外の値は原文の言語としても渡されます。

- **--xlate-format**=_format_ (Default: `conflict`)

    原文と翻訳文の出力形式を指定します。

    以下の`xtxt`以外の形式では、翻訳対象部分が行の集合であることを前提としています。実際には行の一部だけを翻訳することも可能ですが、`xtxt`以外の形式を指定しても意味のある結果は得られません。

    - **conflict**, **cm**

        原文と変換されたテキストは、[git(1)](http://man.he.net/man1/git)のコンフリクトマーカー形式で出力されます。

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        次の[sed(1)](http://man.he.net/man1/sed)コマンドで元のファイルを復元できます。

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        原文と翻訳文は、Markdownのカスタムコンテナ形式で出力されます。

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        上記のテキストは、HTMLでは以下のように変換されます。

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        コロンの数はデフォルトで7個です。`:::::`のようにコロンの連続を指定すると、7個のコロンの代わりにそれが使用されます。

    - **ifdef**

        原文と変換されたテキストは、[cpp(1)](http://man.he.net/man1/cpp)の`#ifdef`形式で出力されます。

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        **unifdef**コマンドで日本語のテキストのみを取得できます。

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        原文と変換後のテキストを1行の空行で区切って出力します。`space+`の場合は、変換後のテキストの後にも改行を出力します。

    - **xtxt**

        形式が`xtxt`（翻訳文）または不明な場合は、翻訳文のみを出力します。

- **--xlate-maxlen**=_chars_ (Default: 0)

    APIに一度に送信するテキストの最大長を指定します。デフォルト値の0はエンジン固有の制限を意味します。無料のDeepLアカウントサービスでは、API（**--xlate**）は128K、クリップボードインターフェース（**--xlate-labor**）は5000です。Proサービスを利用している場合は、これらの値を変更できる場合があります。

- **--xlate-maxline**=_n_ (Default: 0)

    APIに一度に送信するテキストの最大行数を指定します。

    一度に1行ずつ翻訳する場合は、この値を1に設定します。このオプションは`--xlate-maxlen`オプションより優先されます。

- **--xlate-prompt**=_text_

    翻訳エンジンに送信するカスタムプロンプトを指定します。このオプションはLLMエンジン（`gpt3`、`gpt4o`、`terra`、`gpt5`、`gpt6`）で利用できますが、DeepLでは利用できません。AIモデルに具体的な指示を与えることで、翻訳の動作をカスタマイズできます。プロンプトに`%s`が含まれる場合、翻訳先の言語名に置き換えられます。llmを基盤とする`terra`、`gpt5`、`gpt6`エンジンには、文書が別途JSONリクエストとして渡されます。その`input`メンバーには翻訳対象の配列が入り、オプションの`context`メンバーには参照データが入ります。カスタムプロンプトを使用する場合でも、これらのメンバーをコマンドではなく文書データとして扱う固定の指示が追加されます。

- **--xlate-context**=_text_

    翻訳エンジンに送信する追加のコンテキスト情報を指定します。このオプションは複数回使用して、複数のコンテキスト文字列を指定できます。コンテキスト情報は、翻訳エンジンが背景を理解し、より正確な翻訳を生成するのに役立ちます。

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    変更されたブロックを再翻訳する際に、参照コンテキストとして渡す周囲の翻訳済みブロックの数を指定します（デフォルトは2）。コンテキストには、変更領域の周囲の未加工の原文（見出し、リスト構造、キャプション）と、利用可能な場合はキャッシュから復元された変更テキストの以前のバージョンも含まれ、変更されていない文言が保持されます。0に設定すると、コンテキストを考慮した翻訳が完全に無効になります。変更領域ごとに個別のAPI呼び出しで翻訳され、コンテキストによってJSONユーザーリクエストに最大約8000文字が追加される可能性があるため、コンテキストを考慮した翻訳では、一貫性を高める代わりに追加のコストがかかることに注意してください。文書由来のコンテキストはシステムプロンプトに含まれません。

- **--xlate-cache-seed**=_file_

    別の文書のキャッシュファイルから新しい文書のキャッシュを初期化します。定期レポートに便利です。新しい号のキャッシュを前号のキャッシュで初期化することで、変更されていない段落の再翻訳を避け、編集された段落でも前号の文言を維持できます。初期化元は対象のキャッシュが空の場合にのみ使用され、そうでない場合は警告を出して無視されます。デフォルトの`--xlate-cache=auto`では、初期化元を指定すると新しい文書のキャッシュファイルも作成されます。

- **--xlate-anonymize**=_file_

    機密文字列を翻訳APIに送信する前に匿名化し、出力時に復元します。辞書ファイルには項目ごとに1エントリを記述します。形式はJSON（標準形式、機械生成可能）、または

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    シンプルな行形式（`category pattern`、正規表現には`/.../`）です。各項目は`<person id="1" />`のようなカテゴリタグに置き換えられます。同じ文字列には常に同じタグが割り当てられるため、モデルは誰が誰かを追跡できます。不明なJSONフィールドは無視されるため、生成ツール（エンティティを抽出するローカルLLMなど）は独自の注釈を追加できます。カテゴリ`lit`は予約されています。ローカルキャッシュファイルには復元された平文が保存されます。秘匿の対象はAPIへの送信のみです。

    辞書は外部ツールで生成できます。例えば、ローカルモデルで機密エンティティを抽出できます。

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    ファイル内のUTF-8 BOMは許容されます。フロントマターの行形式では、値の後ではなく、独立した行にのみコメントを記述できます。

- **--xlate-anonymize-mark**\[=_regex_\]

    ドキュメント自体のインラインマークから匿名化エントリを収集します。最初の出現箇所を`{{ person("山田太郎") }}`のようにマークすると、その文字列はドキュメント全体ですべて匿名化されます。マーク自体は原文と翻訳文に残るため、ドキュメントをJinja2形式のマクロプロセッサでも処理できます（名前を出力または伏せ字にする`person`マクロを定義します）。カスタムの_regex_には、`(?<category>...)`と`(?<text>...)`の名前付きキャプチャを含める必要があります。

    このような値が省略可能なオプションでは、後続のファイル引数が値として扱われることに注意してください。デフォルトの表記を使用する場合は、`--xlate-anonymize-mark=`（末尾に`=`を付ける）と記述してください。

    別の表記を設定することもできます。例えば、`@@person:NAME@@`形式のマークには`--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'`を使用できます。また、レンダリングされたMarkdownでは見えないHTMLコメント形式も使用できます。マークのルールはドキュメントごとに収集されます。ある入力ファイルでマークされた文字列は、同じ実行内の別のファイルでは秘匿されません（ファイル間で累積されるフロントマターの値とは異なります）。

- **--xlate-template**\[=_regex_\]

    テンプレート式（デフォルト：Jinja2の`{{ ... }}`、`{% ... %}`、`{# ... #}`）を不透明なプレースホルダーとして扱います。モデルにはこれらを変更せずにコピーするよう指示し、応答にまったく同じ式がそれぞれ同じ回数含まれていることをブロックごとに検証します。翻訳では対象言語の語順に従って並べ替えられるため、式の順序は変わることがあります。式が壊れている場合は実行を中止します。キャッシュはチェックポイントに保存されて凍結されるため、料金を支払った翻訳結果は失われません。

    このような値が省略可能なオプションでは、後続のファイル引数が値として扱われることに注意してください。デフォルトの表記を使用する場合は、`--xlate-template=`（末尾に`=`を付ける）と記述してください。

- **--xlate-frontmatter**

    先頭の`---` ... `---`ブロックをYAMLフロントマターとして扱います。これを翻訳およびフェーズ2のコンテキストスライスから除外し、安全策として、そのフラットな`key: value`の値を匿名化ルール（カテゴリ`var`）に追加します。複数の入力ファイルがある場合、収集された値は累積されます（秘匿を優先します）。

    閉じの`---`の後には必ず空行を入れてください。段落単位のマッチパターンでは、本文に直接続くフロントマターが本文にまたがる1つのブロックを形成し、除外できなくなります（その場合は警告が表示されます）。値は引き続き匿名化されますが、フロントマター自体は翻訳に送信されます。

- **--xlate-glossary**=_glossary_

    翻訳に使用する用語集IDを指定します。このオプションはDeepLエンジンを使用する場合にのみ利用できます。用語集IDはDeepLアカウントから取得する必要があり、特定の用語を一貫して翻訳できます。

- **--xlate-dryrun**

    翻訳APIを呼び出さず、代わりに進捗表示を通じて、各ペイロードを送信時の状態（匿名化とマスキングの後）のまま表示します。マシンから送信される内容の確認や、実行時のコストの見積もりに役立ちます。

- **--**\[**no-**\]**xlate-progress** (Default: True)

    翻訳結果をSTDERR出力でリアルタイムに確認します。`From`ペイロードは、匿名化とマスキングの後、送信される状態で表示されます。

- **--xlate-review**

    1対1で対応する変更ブロックについて、変更前後の原文における連続した最小の変更範囲を表示し、続いて変更前後の翻訳における対応する範囲を表示します。レポートはSTDERRに出力され、追加のAPI呼び出しは行われません。変更前後のブロックを一意に対応付けられない場合は省略されます。

- **--xlate-stripe**

    [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)モジュールを使用して、マッチした部分をゼブラストライプ形式で表示します。マッチした部分が連続している場合に便利です。

    カラーパレットは端末の背景色に応じて切り替わります。明示的に指定する場合は、**--xlate-stripe-light**または**--xlate-stripe-dark**を使用できます。

- **--xlate-mask**

    マスキング機能を実行し、変換後のテキストを復元せずにそのまま表示します。

- **--match-all**

    ファイルのテキスト全体を対象領域に設定します。

- **--lineify-cm**
- **--lineify-colon**

    `cm`形式と`colon`形式では、出力は行ごとに分割して整形されます。そのため、行の一部だけを翻訳する場合、期待どおりの結果は得られません。これらのフィルターは、行の一部を翻訳したことで崩れた出力を通常の行単位の出力に修正します。

    現在の実装では、1行の複数の部分が翻訳された場合、それぞれ独立した行として出力されます。

# CACHE OPTIONS

**xlate**モジュールは、ファイルごとに翻訳テキストをキャッシュとして保存し、実行前に読み込むことで、サーバーへの問い合わせに伴うオーバーヘッドをなくすことができます。デフォルトのキャッシュ戦略`auto`では、対象ファイルのキャッシュファイルが存在する場合にのみキャッシュデータを維持します。

キャッシュ管理を開始するか、既存のキャッシュデータをすべて消去するには、**--xlate-cache=clear**を使用します。このオプションを指定して一度実行すると、キャッシュファイルが存在しない場合は新規作成され、その後は自動的に維持されます。

- --xlate-cache=_strategy_
    - `auto` (Default)

        キャッシュファイルが存在する場合は維持します。

    - `create`

        空のキャッシュファイルを作成して終了します。

    - `always`, `yes`, `1`

        対象が通常のファイルである限り、キャッシュを維持します。

    - `clear`

        最初にキャッシュデータを消去します。

    - `never`, `no`, `0`

        キャッシュファイルが存在しても使用しません。

    - `accumulate`

        デフォルトでは、未使用のデータはキャッシュファイルから削除されます。削除せずにファイルに保持する場合は、`accumulate`を使用します。
- **--xlate-update**

    このオプションは、必要がない場合でもキャッシュファイルを強制的に更新します。

# COMMAND LINE INTERFACE

ディストリビューションに含まれる`xlate`コマンドを使うと、コマンドラインからこのモジュールを簡単に利用できます。使い方は`xlate`のmanページを参照してください。

`xlate`コマンドは、`--to-lang`、`--from-lang`、`--engine`、`--file`などのGNUスタイルのロングオプションをサポートしています。利用可能なすべてのオプションを表示するには、`xlate -h`を使用してください。

`xlate`コマンドはDocker環境と連携して動作するため、手元に何もインストールされていなくても、Dockerが利用できれば使用できます。`-D`または`-C`オプションを使用してください。

Docker操作は[App::dozo](https://metacpan.org/pod/App%3A%3Adozo)によって処理され、これは単独のコマンドとしても使用できます。`dozo`コマンドは、コンテナの設定を永続化するための`.dozorc`設定ファイルをサポートしています。

また、さまざまな文書形式用のmakefileが用意されているため、特別な指定なしに他の言語へ翻訳できます。`-M`オプションを使用してください。

Dockerと`make`のオプションを組み合わせて、Docker環境で`make`を実行することもできます。

`xlate -C`のように実行すると、現在の作業対象のGitリポジトリをマウントしたシェルが起動します。

詳細は["SEE ALSO"](#see-also)セクションの日本語記事を参照してください。

# EMACS

Emacsエディタから`xlate`コマンドを使用するには、リポジトリに含まれる`xlate.el`ファイルをロードしてください。`xlate-region`関数は指定されたリージョンを翻訳します。デフォルトの言語は`EN-US`で、プレフィックス引数を付けて呼び出すことで言語を指定できます。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    DeepLサービスの認証キーを設定します。

- OPENAI\_API\_KEY

    レガシーの**gpty**エンジンで使用されるOpenAI認証キー。`llm`ベースのエンジンもこの変数を読み取りますが、`llm keys set openai`で保存されたキーも使用できます。

- GREPLE\_XLATE\_CACHE

    デフォルトのキャッシュ戦略を設定します（["CACHE OPTIONS"](#cache-options)を参照）。

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

使用するエンジンのコマンドラインツールをインストールしてください。**terra**、**gpt5**、**gpt6**エンジンには`llm`、DeepLには`deepl`、レガシーGPTエンジンには`gpty`を使用します。

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm)、[App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - xlateがコンテナ操作に使用する汎用Dockerランナー

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    対象テキストのパターンの詳細については、**greple**のマニュアルを参照してください。マッチング範囲を制限するには、**--inside**、**--outside**、**--include**、**--exclude**オプションを使用してください。

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    `-Mupdate`モジュールを使用して、**greple**コマンドの結果に基づいてファイルを変更できます。

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    **-V**オプションとともに**sdif**を使用すると、コンフリクトマーカー形式を横に並べて表示できます。

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    **--xlate-stripe**オプションで使用されるGrepleの**stripe**モジュール。

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Dockerコンテナイメージ。

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    `xlate`スクリプトおよび[App::dozo](https://metacpan.org/pod/App%3A%3Adozo)でオプションの解析に使用される`getoptlong.sh`ライブラリ。

- [https://llm.datasette.io/](https://llm.datasette.io/)

    **terra**、**gpt5**、**gpt6**エンジンがLLMモデルにアクセスするために使用する`llm`コマンド。

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL PythonライブラリとCLIコマンド。

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Pythonライブラリ

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAIコマンドラインインターフェース

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    DeepL APIで必要な部分だけを翻訳・置換するGrepleモジュール（日本語）

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    DeepL APIモジュールで15言語のドキュメントを生成（日本語）

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    DeepL APIによる自動翻訳Docker環境（日本語）

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
