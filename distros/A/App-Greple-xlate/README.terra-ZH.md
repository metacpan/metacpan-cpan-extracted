# NAME

App::Greple::xlate - greple 的翻译支持模块

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

使用 GPT-6.3 Astra：

    xlate -e gpt6 -t JA file.txt

如果 `llm models` 未列出 `gpt-6.3-astra`，请参阅 [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) 中的模型注册说明。

# VERSION

Version 2.04

# DESCRIPTION

**Greple** **xlate** 模块查找所需的文本块，并将其替换为译文。默认的 `xlate` 引擎是 GPT-6.1 Terra（`llm/terra.pm`），它会调用 [llm](https://llm.datasette.io/) 命令；模块还包含 DeepL（`deepl.pm`）和基于 **gpty** 的旧版引擎。

译文按文件缓存，因此重新运行命令时，未更改的文本不会产生费用。文档经过编辑后，只有更改的段落会再次发送到 API；支持上下文的引擎还会收到周围的译文、更改处周围的原始源文本以及编辑前的段落版本，以便新译文沿用既有措辞（参见 **--xlate-context-window**）。敏感字符串可在传输前隐藏（参见 ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)）。

如果要翻译以 Perl pod 风格编写的文档中的普通文本块，请使用 **greple** 命令以及 `--xlate-engine terra` 和 `perl` 模块，如下所示：

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

在此命令中，模式字符串 `^([\w\pP].*\n)+` 表示以字母、数字或标点字符开头的连续行。此命令会高亮显示待翻译的区域。选项 **--all** 用于输出全文。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

然后添加 `--xlate` 选项以翻译所选区域。此时，命令会找到所需的部分，并将其替换为翻译引擎的输出。

默认情况下，原文和译文以兼容 [git(1)](http://man.he.net/man1/git) 的“冲突标记”格式输出。使用 `ifdef` 格式，可以通过 [unifdef(1)](http://man.he.net/man1/unifdef) 命令轻松获取所需部分。输出格式可通过 **--xlate-format** 选项指定。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

如果要翻译全文，请使用 **--match-all** 选项。这是指定匹配全文的模式 `(?s).+` 的快捷方式。

使用带有 `-V` 选项的 [sdif](https://metacpan.org/pod/App%3A%3Asdif) 命令，可以并排查看冲突标记格式的数据。由于逐字符串比较没有意义，建议使用 `--no-cdif` 选项。如果不需要为文本着色，请指定 `--no-textcolor`（或 `--no-tc`）。

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

处理按指定单位进行，但对于连续的多行非空文本，会将其一起转换为一行。此操作按以下方式执行：

- 删除每行开头和结尾的空白字符。
- 如果一行以全角标点字符结尾，则将其与下一行拼接。
- 如果一行以全角字符结尾，且下一行以全角字符开头，则将两行拼接。
- 如果行尾或下一行行首有一处不是全角字符，则在两行之间插入一个空格进行拼接。

缓存数据基于规范化后的文本进行管理，因此即使进行了不影响规范化结果的修改，缓存的译文数据仍然有效。

此规范化过程仅对第一个（第0个）和偶数编号的模式执行。因此，如果如下指定两个模式，匹配第一个模式的文本将在规范化后处理，而匹配第二个模式的文本则不会进行规范化处理。

    greple -Mxlate -E normalized -E not-normalized

因此，对于需要将多行合并为一行后处理的文本，请使用第一个模式；对于预格式化文本，请使用第二个模式。如果没有文本需要匹配第一个模式，请使用不匹配任何内容的模式，例如 `(?!)`。

# MASKING

有时，文本中有些部分不需要翻译，例如 Markdown 文件中的标签。DeepL 建议在这种情况下，将要排除的文本部分转换为 XML 标签，进行翻译，然后在翻译完成后还原。为支持此功能，可以指定翻译时要屏蔽的部分。

    --xlate-setopt maskfile=MASKPATTERN

这会将文件 `MASKPATTERN` 的每一行解释为正则表达式，翻译与之匹配的字符串，并在处理后还原。以 `#` 开头的行会被忽略。

复杂模式可以用反斜杠转义换行符，写在多行中。

使用 **--xlate-mask** 选项可以查看屏蔽如何转换文本。

屏蔽占位符是格式正确的自闭合 XML 标签，例如 `` `llm models` ``。基于 JSON 的 LLM 引擎会在输入数组中接收这些标签。对于 DeepL，包含标记标签的请求会经过转义并包裹在临时 `<xlate>` 根元素中，同时启用 XML 标签处理，并将每个标记类别注册为非分割标签。在验证和还原占位符之前，会移除该包装元素。

屏蔽功能可防止标记被翻译。要对翻译服务本身隐藏敏感字符串，请参阅 ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)；两者可以同时使用。

此接口为实验性接口，将来可能会发生变化。

# ANONYMIZATION AND TEMPLATES

敏感字符串可以在发送到翻译 API 之前隐藏，并在输出中还原。有三种匿名化规则来源：词典文件（**--xlate-anonymize**）、文档本身中的内联标记（**--xlate-anonymize-mark**）以及 YAML 前置元数据值（**--xlate-frontmatter**）。传输时，每个字符串都会被替换为类别标签，例如 `<person id="1" />`。隐藏仅针对 API 传输：本地缓存文件存储还原后的明文。使用 **--xlate-dryrun** 可以准确检查将要传输的内容。

对于表单类文档（季度报告等），请预先定义参与方并在正文中引用：

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

使用 `--xlate-template` 将模板按语言各翻译一次（当值保存在文件中时还需使用 `--xlate-frontmatter`），然后使用 **pandoc-embedz** 独立模式渲染每个实例——外部配置中 `global:` 下的值完全不会发送到翻译 API：

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

对于内联标记，提供宏定义配置后，同一翻译模板既可以渲染真实姓名，也可以渲染脱敏版本：

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

当文档中包含 embedz 块时，将其排除在翻译之外：

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    对每个匹配区域启动翻译过程。

    不使用此选项时，**greple** 的行为与普通搜索命令相同。因此，可以在实际翻译之前检查文件的哪些部分将被翻译。

    命令结果输出到标准输出，因此必要时可重定向到文件，或者考虑使用 [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate) 模块。

    选项 **--xlate** 会调用 **--xlate-color** 选项，并使用 **--color=never** 选项。

    使用 **--xlate-fold** 选项时，转换后的文本会按指定宽度折行。默认宽度为 70，可通过 **--xlate-fold-width** 选项设置。另为行首续排操作预留了 4 列，因此每行最多可容纳 74 个字符。

- **--xlate-engine**=_engine_

    指定要使用的翻译引擎。

    目前可用的引擎如下

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        使用 `llm models -m gpt-6.1-terra --options` 检查支持情况。此引擎使用单独的 `FILE.xlate-terra-LANG.json` 缓存。要重用之前的默认引擎及其缓存，请使用 `xlate -e gpt5` 或在 Make 中设置 `XLATE_ENGINE=gpt5`。

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) 用于模型注册）
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    引擎模块首先在后端命名空间中查找（先 `llm`，再 `gpty`），然后直接在 `App::Greple::xlate` 下查找。因此，`gpt5` 会加载调用 `llm` 命令的 `App::Greple::xlate::llm::gpt5`，而 `gpt4o` 则会回退到 `App::Greple::xlate::gpty::gpt4o`。使用 `--xlate-setopt backend=gpty` 可强制指定后端。

- **--xlate-labor**
- **--xlabor**

    不调用翻译引擎，而是由您完成翻译工作。待翻译的文本准备好后，会被复制到剪贴板。您需要将其粘贴到表单中，将结果复制到剪贴板，然后按回车键。

- **--xlate-to** (Default: `EN-US`)

    指定目标语言。LLM 引擎接受模型能够理解的任何语言名称或代码；该值会插入翻译提示词中。使用 **DeepL** 引擎时，可通过 `deepl languages` 命令获取可用语言。

- **--xlate-from** (Default: `ORIGINAL`)

    在 `conflict`、`colon` 和 `ifdef` 输出格式中用于标识原文的标签。使用 **DeepL** 引擎时，非默认值也会作为源语言传入。

- **--xlate-format**=_format_ (Default: `conflict`)

    指定原文和译文的输出格式。

    以下除 `xtxt` 之外的格式均假定待翻译部分是由若干行组成的。实际上，可以只翻译一行中的一部分，但指定 `xtxt` 以外的格式不会产生有意义的结果。

    - **conflict**, **cm**

        原文和转换后的文本以 [git(1)](http://man.he.net/man1/git) 冲突标记格式输出。

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        可以使用以下 [sed(1)](http://man.he.net/man1/sed) 命令恢复原始文件。

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        原文和译文以 Markdown 自定义容器样式输出。

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        上述文本在 HTML 中将翻译为以下内容。

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        默认使用 7 个冒号。如果指定了类似 `:::::` 的冒号序列，则使用该序列代替 7 个冒号。

    - **ifdef**

        原文和转换后的文本以 [cpp(1)](http://man.he.net/man1/cpp) `#ifdef` 格式输出。

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        可以通过 **unifdef** 命令只提取日文文本：

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        原文和转换后的文本以一个空行分隔输出。对于 `space+`，还会在转换后的文本之后输出一个换行符。

    - **xtxt**

        如果格式为 `xtxt`（译文）或未知，则仅输出译文。

- **--xlate-maxlen**=_chars_ (Default: 0)

    指定一次发送给 API 的最大文本长度。默认值 0 表示使用引擎自身的限制：对于免费的 DeepL 账户服务，API（**--xlate**）的限制为 128K，剪贴板接口（**--xlate-labor**）的限制为 5000。如果使用 Pro 服务，您也许可以更改这些值。

- **--xlate-maxline**=_n_ (Default: 0)

    指定一次发送给 API 的最大文本行数。

    如果希望一次翻译一行，请将此值设为 1。此选项优先于 `--xlate-maxlen` 选项。

- **--xlate-prompt**=_text_

    指定发送给翻译引擎的自定义提示词。此选项适用于 LLM 引擎（`gpt3`、`gpt4o`、`terra`、`gpt5`、`gpt6`），但不适用于 DeepL。您可以通过向 AI 模型提供具体指令来自定义翻译行为。如果提示词包含 `%s`，它将被替换为目标语言名称。对于由 llm 支持的 `terra`、`gpt5` 和 `gpt6` 引擎，文档以 JSON 请求的形式单独提供，其中 `input` 成员是待翻译的数组，可选的 `context` 成员包含参考数据。即使使用自定义提示词，也会附加一条固定指令，将这些成员视为文档数据而非命令。

- **--xlate-context**=_text_

    指定发送给翻译引擎的附加上下文信息。此选项可多次使用，以提供多个上下文字符串。上下文信息有助于翻译引擎理解背景并生成更准确的译文。

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    重新翻译已更改的文本块时，作为参考上下文传入的周围已翻译文本块数量（默认值为 2）。上下文还包括更改区域周围的原始源文本（标题、列表结构、说明文字），以及从缓存中恢复的已更改文本的先前版本（如有），以便保留未更改部分的措辞。设为 0 可完全禁用上下文感知翻译。请注意，每个更改区域都通过单独的 API 调用进行翻译，而上下文可能会使 JSON 用户请求增加约 8000 个字符，因此上下文感知翻译需要付出一些额外成本以换取一致性。从文档中提取的上下文不会放入系统提示词中。

- **--xlate-cache-seed**=_file_

    使用另一个文档的缓存文件初始化新文档的缓存。这对定期报告很有用：用上一期的缓存为新一期初始化缓存，这样未更改的段落无需重新翻译，而已编辑的段落可以保留上一期的措辞。仅当目标缓存为空时才使用种子缓存；否则会将其忽略并发出警告。使用默认的 `--xlate-cache=auto` 时，指定种子缓存还会自动创建新文档的缓存文件。

- **--xlate-anonymize**=_file_

    在将敏感字符串发送到翻译 API 之前将其匿名化，并在输出中还原。字典文件中每个条目对应一个项目：可以使用 JSON 格式（规范格式，可由机器生成）

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    或简单行格式（`category pattern`，正则表达式使用 `/.../`）。每个项目都会被替换为 `<person id="1" />` 之类的类别标签；相同的字符串始终使用相同的标签，以便模型区分不同实体。未知的 JSON 字段会被忽略，因此生成工具（例如提取实体的本地 LLM）可以添加自己的注释。类别 `lit` 为保留类别。本地缓存文件仍存储还原后的明文：隐藏仅针对 API 传输。

    字典可由外部工具生成，例如由本地模型提取敏感实体：

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    文件中允许存在 UTF-8 BOM。前置元数据行格式中的值只能在独立行上附带注释，不能在值后附加注释。

- **--xlate-anonymize-mark**\[=_regex_\]

    从文档自身的内联标记中收集匿名化条目。将首次出现的字符串标记为 `{{ person("山田太郎") }}` 这样的形式，文档中所有出现该字符串的地方都会被匿名化。标记本身会保留在源文档和译文中，因此文档也可以由 Jinja2 风格的宏处理器处理（定义 `person` 宏以输出或遮盖名称）。自定义的 _regex_ 必须包含 `(?<category>...)` 和 `(?<text>...)` 命名捕获组。

    请注意，对于这种值可选的选项，后面的文件参数会被当作其值：使用默认标记形式时，请写成 `--xlate-anonymize-mark=`（末尾带有 `=`）。

    可以配置其他标记形式，例如使用 `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` 表示 `@@person:NAME@@` 风格的标记，或使用在渲染后的 Markdown 中不可见的 HTML 注释形式。标记规则按文档收集：在一个输入文件中标记的字符串不会在同一次运行的另一个文件中被隐藏（前置元数据值则不同，会跨文件累积）。

- **--xlate-template**\[=_regex_\]

    将模板表达式（默认：Jinja2 的 `{{ ... }}`、`{% ... %}`、`{# ... #}`）视为不透明的占位符：指示模型原样复制，并逐块验证响应包含完全相同的表达式，且每个表达式的出现次数相同。表达式的顺序可以改变，因为翻译时可以合理地调整顺序以符合目标语言的语序。表达式损坏会中止运行；缓存会创建检查点并冻结，因此已付费的内容不会丢失。

    请注意，对于这种值可选的选项，后面的文件参数会被当作其值：使用默认标记形式时，请写成 `--xlate-template=`（末尾带有 `=`）。

- **--xlate-frontmatter**

    将开头的 `---` ... `---` 块视为 YAML 前置元数据：将其排除在翻译和第二阶段的上下文片段之外，并将其扁平的 `key: value` 值添加到匿名化规则中（类别 `var`），作为安全保障。处理多个输入文件时，收集的值会累积（宁可多隐藏）。

    务必在结束标记 `---` 后留一个空行。使用段落式匹配模式时，紧接正文的前置元数据会与正文形成一个跨界块，排除规则无法将其排除（此时会打印警告）；其中的值仍会被匿名化，但前置元数据本身会被发送以供翻译。

- **--xlate-glossary**=_glossary_

    指定用于翻译的术语表 ID。此选项仅在使用 DeepL 引擎时可用。术语表 ID 应从您的 DeepL 账户获取，它可确保特定术语的翻译保持一致。

- **--xlate-dryrun**

    不调用翻译 API；而是通过进度显示，准确展示每个载荷在匿名化和掩蔽后将被传输的内容。此选项可用于检查哪些内容会离开本机，以及估算一次运行的费用。

- **--**\[**no-**\]**xlate-progress** (Default: True)

    在标准错误输出中实时查看翻译结果。`From` 载荷会以匿名化和掩蔽后的实际传输形式显示。

- **--xlate-review**

    对于一对一变更的块，先显示新旧源文本中最小的连续变更片段，再显示新旧译文中的对应片段。报告写入标准错误输出，不会额外调用 API；如果无法明确配对新旧块，则不生成报告。

- **--xlate-stripe**

    使用 [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) 模块以斑马纹方式显示匹配部分。当匹配部分首尾相连时，此功能很有用。

    调色板会根据终端的背景颜色切换。如果要显式指定，可以使用 **--xlate-stripe-light** 或 **--xlate-stripe-dark**。

- **--xlate-mask**

    执行掩蔽功能，并直接显示转换后的文本，不进行还原。

- **--match-all**

    将文件的整个文本设为目标区域。

- **--lineify-cm**
- **--lineify-colon**

    对于 `cm` 和 `colon` 格式，输出会逐行拆分并格式化。因此，如果只翻译一行中的一部分，就无法获得预期结果。这些过滤器会将因翻译部分行而损坏的输出修复为正常的逐行输出。

    在当前实现中，如果一行中有多个部分被翻译，它们会作为独立的行输出。

# CACHE OPTIONS

**xlate** 模块可以为每个文件存储翻译文本缓存，并在执行前读取，以避免向服务器发出请求的开销。使用默认缓存策略 `auto` 时，仅当目标文件的缓存文件存在时才会维护缓存数据。

使用 **--xlate-cache=clear** 启用缓存管理或清除所有现有缓存数据。使用此选项执行后，如果缓存文件不存在，将创建一个新的缓存文件，并在此后自动维护。

- --xlate-cache=_strategy_
    - `auto` (Default)

        如果缓存文件存在，则维护它。

    - `create`

        创建空缓存文件并退出。

    - `always`, `yes`, `1`

        只要目标是普通文件，就维护缓存。

    - `clear`

        先清除缓存数据。

    - `never`, `no`, `0`

        即使缓存文件存在，也绝不使用。

    - `accumulate`

        默认情况下，未使用的数据会从缓存文件中删除。如果不想删除这些数据，而要将其保留在文件中，请使用 `accumulate`。
- **--xlate-update**

    即使没有必要，此选项也会强制更新缓存文件。

# COMMAND LINE INTERFACE

使用发行包中包含的 `xlate` 命令，可以轻松地从命令行使用此模块。用法请参阅 `xlate` 手册页。

`xlate` 命令支持 GNU 风格的长选项，例如 `--to-lang`、`--from-lang`、`--engine` 和 `--file`。使用 `xlate -h` 查看所有可用选项。

`xlate` 命令可与 Docker 环境配合使用，因此即使本地没有安装任何相关组件，只要 Docker 可用，就能使用该命令。请使用 `-D` 或 `-C` 选项。

Docker 操作由 [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) 处理，它也可以用作独立命令。`dozo` 命令支持通过 `.dozorc` 配置文件持久保存容器设置。

此外，由于提供了适用于各种文档样式的 Makefile，无需特殊设置即可翻译成其他语言。请使用 `-M` 选项。

还可以组合使用 Docker 和 `make` 选项，以便在 Docker 环境中运行 `make`。

运行 `xlate -C` 这样的命令会启动一个 shell，并挂载当前工作 Git 仓库。

详情请阅读 ["SEE ALSO"](#see-also) 一节中的日文文章。

# EMACS

加载仓库中包含的 `xlate.el` 文件，即可在 Emacs 编辑器中使用 `xlate` 命令。`xlate-region` 函数翻译指定区域。默认语言为 `EN-US`，调用时可以通过前缀参数指定语言。

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    设置 DeepL 服务的身份验证密钥。

- OPENAI\_API\_KEY

    OpenAI 身份验证密钥，供旧版 **gpty** 引擎使用。基于 `llm` 的引擎也会读取此变量，但使用 `llm keys set openai` 存储的密钥同样有效。

- GREPLE\_XLATE\_CACHE

    设置默认缓存策略（参见 ["CACHE OPTIONS"](#cache-options)）。

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

为所用引擎安装相应的命令行工具：`llm` 适用于 **terra**、**gpt5** 和 **gpt6** 引擎，`deepl` 适用于 DeepL，`gpty` 适用于旧版 GPT 引擎。

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm)、[App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - xlate 用于容器操作的通用 Docker 运行工具

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    有关目标文本模式的详情，请参阅 **greple** 手册。使用 **--inside**、**--outside**、**--include**、**--exclude** 选项限制匹配区域。

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    可以使用 `-Mupdate` 模块，根据 **greple** 命令的结果修改文件。

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    使用 **sdif** 和 **-V** 选项并排显示冲突标记格式的内容。

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    通过 **--xlate-stripe** 选项使用的 Greple **stripe** 模块。

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Docker 容器镜像。

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    用于 `xlate` 脚本和 [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) 中选项解析的 `getoptlong.sh` 库。

- [https://llm.datasette.io/](https://llm.datasette.io/)

    `llm` 命令，供 **terra**、**gpt5** 和 **gpt6** 引擎访问 LLM 模型。

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL Python 库和 CLI 命令。

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Python 库

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI 命令行界面

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    使用 DeepL API 仅翻译和替换必要部分的 Greple 模块（日语）

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    使用 DeepL API 模块生成 15 种语言的文档（日语）

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    使用 DeepL API 的自动翻译 Docker 环境（日语）

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
