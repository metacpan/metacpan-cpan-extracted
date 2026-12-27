# NAME

App::Greple::xlate - greple용 번역 지원 모듈

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

GPT-6.3 Astra를 사용하려면:

    xlate -e gpt6 -t JA file.txt

`llm models`에 `gpt-6.3-astra`가 나열되지 않으면 [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6)의 모델 등록 지침을 참조하세요.

# VERSION

Version 2.04

# DESCRIPTION

**Greple** **xlate** 모듈은 원하는 텍스트 블록을 찾아 번역된 텍스트로 대체합니다. 기본 `xlate` 엔진은 [llm](https://llm.datasette.io/) 명령을 호출하는 GPT-6.1 Terra(`llm/terra.pm`)이며, DeepL(`deepl.pm`)과 기존 **gpty** 기반 엔진도 포함되어 있습니다.

번역은 파일별로 캐시되므로 명령을 다시 실행할 때 변경되지 않은 텍스트에는 비용이 들지 않습니다. 문서를 편집하면 변경된 단락만 API로 다시 전송됩니다. 컨텍스트를 인식하는 엔진에는 주변 번역, 변경 부분 주변의 원본 텍스트, 편집된 단락의 이전 버전도 전달되므로 새 번역에서도 기존 표현이 유지됩니다(**--xlate-context-window** 참조). 민감한 문자열은 전송 전에 숨길 수 있습니다(["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates) 참조).

Perl의 pod 스타일로 작성된 문서에서 일반 텍스트 블록을 번역하려면 다음과 같이 **greple** 명령에 `--xlate-engine terra` 및 `perl` 모듈을 사용하세요.

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

이 명령에서 패턴 문자열 `^([\w\pP].*\n)+`은 영숫자 및 문장 부호로 시작하는 연속된 줄을 의미합니다. 이 명령은 번역할 영역을 강조 표시합니다. **--all** 옵션은 전체 텍스트를 출력하는 데 사용됩니다.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

그런 다음 `--xlate` 옵션을 추가하여 선택한 영역을 번역합니다. 그러면 원하는 부분을 찾아 번역 엔진의 출력으로 대체합니다.

기본적으로 원문과 번역문은 [git(1)](http://man.he.net/man1/git)와 호환되는 "충돌 마커" 형식으로 출력됩니다. `ifdef` 형식을 사용하면 [unifdef(1)](http://man.he.net/man1/unifdef) 명령으로 원하는 부분을 쉽게 추출할 수 있습니다. 출력 형식은 **--xlate-format** 옵션으로 지정할 수 있습니다.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

전체 텍스트를 번역하려면 **--match-all** 옵션을 사용하세요. 이는 전체 텍스트와 일치하는 패턴 `(?s).+`를 지정하는 단축 방법입니다.

충돌 마커 형식의 데이터는 [sdif](https://metacpan.org/pod/App%3A%3Asdif) 명령에 `-V` 옵션을 사용하여 나란히 볼 수 있습니다. 문자열 단위로 비교하는 것은 의미가 없으므로 `--no-cdif` 옵션을 권장합니다. 텍스트에 색상을 적용할 필요가 없다면 `--no-textcolor`(또는 `--no-tc`)를 지정하세요.

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

처리는 지정된 단위로 수행되지만, 비어 있지 않은 텍스트의 여러 줄이 연속되는 경우에는 함께 한 줄로 변환됩니다. 이 작업은 다음과 같이 수행됩니다.

- 각 줄의 시작과 끝에서 공백을 제거합니다.
- 줄이 전각 문장 부호로 끝나면 다음 줄과 이어 붙입니다.
- 줄이 전각 문자로 끝나고 다음 줄이 전각 문자로 시작하면 두 줄을 이어 붙입니다.
- 줄의 끝이나 시작 중 어느 한쪽이 전각 문자가 아니면 공백 문자를 삽입하여 이어 붙입니다.

캐시 데이터는 정규화된 텍스트를 기준으로 관리되므로 정규화 결과에 영향을 주지 않는 수정이 이루어져도 캐시된 번역 데이터는 계속 유효합니다.

이 정규화 과정은 첫 번째(0번) 패턴과 짝수 번호 패턴에만 수행됩니다. 따라서 다음과 같이 두 패턴을 지정하면 첫 번째 패턴과 일치하는 텍스트는 정규화 후 처리되고, 두 번째 패턴과 일치하는 텍스트에는 정규화가 수행되지 않습니다.

    greple -Mxlate -E normalized -E not-normalized

따라서 여러 줄을 한 줄로 합쳐 처리할 텍스트에는 첫 번째 패턴을 사용하고, 미리 서식이 지정된 텍스트에는 두 번째 패턴을 사용하십시오. 첫 번째 패턴에 일치시킬 텍스트가 없다면 `(?!)`처럼 아무것도 일치하지 않는 패턴을 사용하십시오.

# MASKING

때로는 번역하지 않아야 할 텍스트가 있습니다. 예를 들어 마크다운 파일의 태그가 있습니다. DeepL은 이러한 경우 제외할 텍스트 부분을 XML 태그로 변환하여 번역한 다음 번역이 완료된 후 복원할 것을 권장합니다. 이를 지원하기 위해 번역 시 마스킹할 부분을 지정할 수 있습니다.

    --xlate-setopt maskfile=MASKPATTERN

이렇게 하면 `MASKPATTERN` 파일의 각 줄을 정규 표현식으로 해석하고, 이에 일치하는 문자열을 변환한 다음 처리 후 복원합니다. `#`로 시작하는 줄은 무시됩니다.

복잡한 패턴은 백슬래시로 이스케이프한 줄바꿈을 사용하여 여러 줄에 걸쳐 작성할 수 있습니다.

**--xlate-mask** 옵션으로 마스킹에 의해 텍스트가 어떻게 변환되는지 확인할 수 있습니다.

마스크 플레이스홀더는 `` `llm models` ``와 같은 올바른 형식의 자체 닫기 XML 태그입니다. JSON 기반 LLM 엔진은 입력 배열에서 이 태그를 받습니다. DeepL의 경우 마커 태그가 포함된 요청을 이스케이프하고 임시 `<xlate>` 루트로 감싸며, XML 태그 처리를 활성화하고 각 마커 범주를 분할하지 않는 태그로 등록합니다. 플레이스홀더를 검증하고 복원하기 전에 래퍼가 제거됩니다.

마스킹은 마크업이 번역되지 않도록 보호합니다. 민감한 문자열을 번역 서비스 자체에 숨기려면 ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)을 참조하십시오. 두 기능을 함께 사용할 수 있습니다.

이 인터페이스는 실험적이며 향후 변경될 수 있습니다.

# ANONYMIZATION AND TEMPLATES

민감한 문자열을 번역 API로 전송하기 전에 숨기고 출력에서 복원할 수 있습니다. 익명화 규칙의 소스는 사전 파일(**--xlate-anonymize**), 문서 자체의 인라인 마크(**--xlate-anonymize-mark**), YAML 프런트 매터 값(**--xlate-frontmatter**)의 세 가지입니다. 전송 중에는 각 문자열이 `<person id="1" />`와 같은 범주 태그로 대체됩니다. 숨김은 API 전송에만 적용되며, 로컬 캐시 파일에는 복원된 일반 텍스트가 저장됩니다. 실제로 전송될 내용을 정확히 확인하려면 **--xlate-dryrun**을 사용하십시오.

정형 문서(분기 보고서 등)의 경우 관련 주체를 미리 정의하고 본문에서 참조하십시오.

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

`--xlate-template`를 사용하여 언어별로 템플릿을 한 번씩 번역하고, 값이 파일에 저장되어 있으면 `--xlate-frontmatter`도 사용한 다음, **pandoc-embedz** 독립 실행 모드로 각 사례를 렌더링하십시오. 외부 설정의 `global:` 아래에 있는 값은 번역 API에 전혀 전달되지 않습니다.

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

인라인 마크의 경우 매크로 정의 설정을 제공하면 동일한 번역 템플릿에서 실제 이름이나 가려진 버전을 렌더링할 수 있습니다.

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

문서에 embedz 블록이 포함되어 있으면 번역에서 제외합니다:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    일치하는 각 영역에 대해 번역 프로세스를 실행합니다.

    이 옵션이 없으면 **greple**는 일반 검색 명령으로 동작합니다. 따라서 실제 작업을 실행하기 전에 파일의 어느 부분이 번역 대상인지 확인할 수 있습니다.

    명령 결과는 표준 출력으로 전달되므로 필요한 경우 파일로 리디렉션하거나 [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate) 모듈을 사용하는 것을 고려하세요.

    **--xlate** 옵션은 **--xlate-color** 옵션을 **--color=never** 옵션과 함께 호출합니다.

    **--xlate-fold** 옵션을 사용하면 변환된 텍스트가 지정된 너비로 줄바꿈됩니다. 기본 너비는 70이며 **--xlate-fold-width** 옵션으로 설정할 수 있습니다. 이어 붙이기 작업을 위해 4칸이 예약되어 있으므로 각 줄에는 최대 74자를 넣을 수 있습니다.

- **--xlate-engine**=_engine_

    사용할 번역 엔진을 지정합니다.

    현재 다음 엔진을 사용할 수 있습니다.

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        `llm models -m gpt-6.1-terra --options`로 지원 여부를 확인하세요. 이 엔진은 별도의 `FILE.xlate-terra-LANG.json` 캐시를 사용합니다. 이전 기본 엔진과 해당 캐시를 재사용하려면 `xlate -e gpt5`를 사용하거나 Make에서 `XLATE_ENGINE=gpt5`를 설정하세요.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    모델 등록은 [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) 참조)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    엔진 모듈은 먼저 백엔드 네임스페이스(`llm`, 그다음 `gpty`)에서 검색한 후 `App::Greple::xlate` 바로 아래에서 검색합니다. 따라서 `gpt5`는 `llm` 명령을 호출하는 `App::Greple::xlate::llm::gpt5`를 로드하는 반면, `gpt4o`는 `App::Greple::xlate::gpty::gpt4o`로 대체됩니다. 특정 백엔드를 강제로 지정하려면 `--xlate-setopt backend=gpty`를 사용하세요.

- **--xlate-labor**
- **--xlabor**

    번역 엔진을 호출하는 대신 사용자가 직접 작업해야 합니다. 번역할 텍스트가 준비되면 클립보드에 복사됩니다. 이를 양식에 붙여 넣고 결과를 클립보드에 복사한 다음 Enter 키를 누르세요.

- **--xlate-to** (Default: `EN-US`)

    대상 언어를 지정합니다. LLM 엔진은 모델이 이해하는 모든 언어 이름이나 코드를 허용하며, 이는 번역 프롬프트에 삽입됩니다. **DeepL** 엔진을 사용할 때는 `deepl languages` 명령으로 사용 가능한 언어를 확인할 수 있습니다.

- **--xlate-from** (Default: `ORIGINAL`)

    `conflict`, `colon`, `ifdef` 출력 형식에서 원문에 사용하는 레이블입니다. **DeepL** 엔진에서는 기본값이 아닌 값이 원본 언어로도 전달됩니다.

- **--xlate-format**=_format_ (Default: `conflict`)

    원문과 번역문의 출력 형식을 지정합니다.

    다음 형식 중 `xtxt` 이외의 형식은 번역할 부분이 여러 줄로 이루어져 있다고 가정합니다. 실제로는 한 줄의 일부만 번역할 수도 있지만, `xtxt` 이외의 형식을 지정하면 의미 있는 결과가 나오지 않습니다.

    - **conflict**, **cm**

        원문과 변환된 텍스트가 [git(1)](http://man.he.net/man1/git) 충돌 마커 형식으로 출력됩니다.

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        다음 [sed(1)](http://man.he.net/man1/sed) 명령으로 원본 파일을 복구할 수 있습니다.

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        원문과 번역문이 Markdown의 사용자 정의 컨테이너 스타일로 출력됩니다.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        위 텍스트는 HTML에서 다음과 같이 변환됩니다.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        콜론의 기본 개수는 7개입니다. `:::::`와 같이 콜론 시퀀스를 지정하면 7개의 콜론 대신 해당 시퀀스가 사용됩니다.

    - **ifdef**

        원문과 변환된 텍스트가 [cpp(1)](http://man.he.net/man1/cpp) `#ifdef` 형식으로 출력됩니다.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        **unifdef** 명령으로 일본어 텍스트만 추출할 수 있습니다:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        원문과 변환된 텍스트는 빈 줄 하나로 구분하여 출력됩니다. `space+`의 경우 변환된 텍스트 뒤에도 줄바꿈을 출력합니다.

    - **xtxt**

        형식이 `xtxt`(번역된 텍스트)이거나 알 수 없는 형식이면 번역된 텍스트만 출력됩니다.

- **--xlate-maxlen**=_chars_ (Default: 0)

    한 번에 API로 전송할 텍스트의 최대 길이를 지정합니다. 기본값 0은 엔진 자체의 제한을 의미합니다. 무료 DeepL 계정 서비스의 경우 API(**--xlate**)는 128K, 클립보드 인터페이스(**--xlate-labor**)는 5000입니다. Pro 서비스를 사용하는 경우 이 값을 변경할 수 있습니다.

- **--xlate-maxline**=_n_ (Default: 0)

    한 번에 API로 전송할 텍스트의 최대 줄 수를 지정합니다.

    한 번에 한 줄씩 번역하려면 이 값을 1로 설정합니다. 이 옵션은 `--xlate-maxlen` 옵션보다 우선합니다.

- **--xlate-prompt**=_text_

    번역 엔진으로 전송할 사용자 지정 프롬프트를 지정합니다. 이 옵션은 LLM 엔진(`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`)에서 사용할 수 있지만 DeepL에서는 사용할 수 없습니다. AI 모델에 구체적인 지침을 제공하여 번역 동작을 사용자 지정할 수 있습니다. 프롬프트에 `%s`이 있으면 대상 언어 이름으로 대체됩니다. LLM 기반 `terra`, `gpt5` 및 `gpt6` 엔진에는 문서가 별도의 JSON 요청으로 제공됩니다. 이 요청의 `input` 멤버는 번역할 배열이며, 선택적 `context` 멤버에는 참조 데이터가 포함됩니다. 사용자 지정 프롬프트를 사용하더라도 이 멤버들을 명령이 아닌 문서 데이터로 취급하는 고정 지침이 추가됩니다.

- **--xlate-context**=_text_

    번역 엔진으로 전송할 추가 문맥 정보를 지정합니다. 이 옵션을 여러 번 사용하여 여러 문맥 문자열을 제공할 수 있습니다. 문맥 정보는 번역 엔진이 배경을 이해하고 더 정확한 번역을 생성하는 데 도움이 됩니다.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    변경된 블록을 다시 번역할 때 참조 문맥으로 전달할 주변 번역 블록의 수입니다(기본값 2). 문맥에는 변경된 영역 주변의 원본 텍스트(제목, 목록 구조, 캡션)와 캐시에서 복구할 수 있는 경우 변경된 텍스트의 이전 버전도 포함되어, 변경되지 않은 문구를 유지합니다. 문맥 인식 번역을 완전히 비활성화하려면 0으로 설정합니다. 변경된 각 영역은 별도의 API 호출로 번역되며 문맥으로 인해 JSON 사용자 요청에 최대 약 8000자가 추가될 수 있으므로, 문맥 인식 번역은 일관성을 위해 추가 비용이 발생할 수 있습니다. 문서에서 가져온 문맥은 시스템 프롬프트에 포함되지 않습니다.

- **--xlate-cache-seed**=_file_

    다른 문서의 캐시 파일로 새 문서의 캐시를 초기화합니다. 정기 보고서에 유용합니다. 이전 호의 캐시로 새 호의 캐시를 초기화하면 변경되지 않은 단락은 다시 번역하지 않고 편집된 단락은 이전 호의 문구를 유지합니다. 초기화용 캐시는 대상 캐시가 비어 있을 때만 사용되며, 그렇지 않으면 경고와 함께 무시됩니다. 기본값인 `--xlate-cache=auto`에서는 초기화용 캐시를 지정하면 새 문서의 캐시 파일도 생성됩니다.

- **--xlate-anonymize**=_file_

    민감한 문자열을 번역 API로 보내기 전에 익명화하고 출력에서 복원합니다. 사전 파일에는 항목당 하나의 엔트리를 지정합니다. JSON(정규 형식, 기계 생성 가능)으로 지정하거나

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    간단한 줄 형식(정규식에는 `category pattern`, `/.../`)으로 지정합니다. 각 항목은 `<person id="1" />`과 같은 범주 태그로 대체됩니다. 동일한 문자열에는 항상 동일한 태그가 부여되므로 모델이 각 인물을 구분할 수 있습니다. 알 수 없는 JSON 필드는 무시되므로 생성 도구(예: 엔티티를 추출하는 로컬 LLM)가 자체 주석을 추가할 수 있습니다. 범주 `lit`은 예약되어 있습니다. 로컬 캐시 파일에는 여전히 복원된 일반 텍스트가 저장됩니다. 은폐 대상은 API 전송에 한정됩니다.

    사전은 외부 도구로 생성할 수 있습니다. 예를 들어 로컬 모델로 민감한 엔티티를 추출할 수 있습니다.

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    파일에 UTF-8 BOM이 있어도 허용됩니다. 프런트 매터 줄 형식의 값에는 별도 줄에만 후행 주석을 둘 수 있으며, 값 뒤에는 둘 수 없습니다.

- **--xlate-anonymize-mark**\[=_regex_\]

    문서 자체의 인라인 표시에서 익명화 엔트리를 수집합니다. 첫 등장 위치를 `{{ person("山田太郎") }}`처럼 표시하면 문서 전체에서 해당 문자열이 등장하는 모든 위치가 익명화됩니다. 표시 자체는 원문과 번역문에 남으므로 Jinja2 스타일의 매크로 프로세서로도 문서를 처리할 수 있습니다(이름을 출력하거나 가리도록 `person` 매크로를 정의). 사용자 지정 _regex_에는 이름이 지정된 캡처 `(?<category>...)`와 `(?<text>...)`이 포함되어야 합니다.

    이처럼 값이 선택 사항인 옵션에서는 뒤따르는 파일 인수가 값으로 취급됩니다. 기본 표기법을 사용할 때는 `--xlate-anonymize-mark=`처럼 작성하세요(끝에 `=` 추가).

    다른 표기법을 설정할 수도 있습니다. 예를 들어 `@@person:NAME@@` 스타일 표시에는 `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'`를 사용하거나, 렌더링된 Markdown에서 보이지 않는 HTML 주석 형식을 사용할 수 있습니다. 표시 규칙은 문서별로 수집됩니다. 한 입력 파일에서 표시된 문자열은 같은 실행의 다른 파일에서는 은폐되지 않습니다(파일 간에 누적되는 프런트 매터 값과는 다름).

- **--xlate-template**\[=_regex_\]

    템플릿 표현식(기본값: Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`)을 내용을 해석하지 않는 플레이스홀더로 취급합니다. 모델에 이를 변경 없이 복사하도록 지시하고, 응답에 정확히 동일한 표현식이 각각 동일한 횟수만큼 포함되어 있는지 블록별로 확인합니다. 번역 시 대상 언어의 어순에 맞게 순서를 바꾸는 것은 정당하므로 표현식의 순서는 달라질 수 있습니다. 표현식이 손상되면 실행이 중단됩니다. 캐시는 체크포인트에 저장되고 동결되므로 비용을 지불한 결과가 손실되지 않습니다.

    이처럼 값이 선택 사항인 옵션에서는 뒤따르는 파일 인수가 값으로 취급됩니다. 기본 표기법을 사용할 때는 `--xlate-template=`처럼 작성하세요(끝에 `=` 추가).

- **--xlate-frontmatter**

    맨 앞의 `---` ... `---` 블록을 YAML 프런트 매터로 취급합니다. 이를 번역과 2단계 컨텍스트 슬라이스에서 제외하고, 안전장치로 그 안의 평면적인 `key: value` 값을 익명화 규칙(범주 `var`)에 추가합니다. 입력 파일이 여러 개인 경우 수집된 값은 누적됩니다(은폐를 우선하는 방향으로 처리).

    닫는 `---` 뒤에는 항상 빈 줄을 두세요. 문단 형식의 일치 패턴을 사용할 때 프런트 매터가 본문에 바로 이어지면 둘을 가로지르는 하나의 블록이 되어 제외 처리가 적용되지 않습니다(이 경우 경고가 출력됩니다). 값은 여전히 익명화되지만 프런트 매터 자체는 번역을 위해 전송됩니다.

- **--xlate-glossary**=_glossary_

    번역에 사용할 용어집 ID를 지정합니다. 이 옵션은 DeepL 엔진을 사용할 때만 사용할 수 있습니다. 용어집 ID는 DeepL 계정에서 발급받아야 하며, 특정 용어를 일관되게 번역하도록 합니다.

- **--xlate-dryrun**

    번역 API를 호출하지 않고 대신 각 페이로드가 전송될 그대로의 모습으로 진행 상황 표시에 표시합니다(익명화 및 마스킹 후). 머신에서 전송되는 내용을 확인하고 실행 비용을 추정하는 데 유용합니다.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    번역 결과를 STDERR 출력에서 실시간으로 확인합니다. `From` 페이로드는 익명화 및 마스킹 후 전송되는 그대로 표시됩니다.

- **--xlate-review**

    일대일로 대응하는 변경된 블록에 대해 이전 및 새 원문에서 변경된 부분을 포함하는 가장 작은 연속 범위를 표시한 다음, 이전 및 새 번역에서 그에 대응하는 범위를 표시합니다. 보고서는 STDERR에 출력되며 추가 API 호출은 발생하지 않습니다. 이전 블록과 새 블록을 모호하지 않게 짝지을 수 없는 경우에는 보고서를 생략합니다.

- **--xlate-stripe**

    [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) 모듈을 사용하여 일치한 부분을 얼룩말 줄무늬 방식으로 표시합니다. 일치한 부분들이 서로 바로 이어져 있을 때 유용합니다.

    터미널의 배경색에 따라 색상 팔레트가 전환됩니다. 명시적으로 지정하려면 **--xlate-stripe-light** 또는 **--xlate-stripe-dark**를 사용할 수 있습니다.

- **--xlate-mask**

    마스킹 함수를 실행하고 변환된 텍스트를 복원하지 않고 그대로 표시합니다.

- **--match-all**

    파일의 전체 텍스트를 대상 영역으로 설정합니다.

- **--lineify-cm**
- **--lineify-colon**

    `cm` 및 `colon` 형식의 경우 출력은 줄 단위로 분할되어 서식이 지정됩니다. 따라서 줄의 일부만 번역하면 예상한 결과를 얻을 수 없습니다. 이 필터는 줄의 일부를 번역하여 손상된 출력을 정상적인 줄 단위 출력으로 수정합니다.

    현재 구현에서는 한 줄의 여러 부분이 번역되면 각각 독립된 줄로 출력됩니다.

# CACHE OPTIONS

**xlate** 모듈은 파일별로 번역된 텍스트를 캐시에 저장하고 실행 전에 읽어 서버에 요청하는 오버헤드를 없앨 수 있습니다. 기본 캐시 전략인 `auto`에서는 대상 파일의 캐시 파일이 존재할 때만 캐시 데이터를 유지합니다.

캐시 관리를 시작하거나 기존 캐시 데이터를 모두 정리하려면 **--xlate-cache=clear**를 사용합니다. 이 옵션으로 한 번 실행하면 캐시 파일이 없는 경우 새로 생성되고 이후 자동으로 유지됩니다.

- --xlate-cache=_strategy_
    - `auto` (Default)

        캐시 파일이 존재하면 유지합니다.

    - `create`

        빈 캐시 파일을 생성하고 종료합니다.

    - `always`, `yes`, `1`

        대상이 일반 파일이면 캐시를 무조건 유지합니다.

    - `clear`

        먼저 캐시 데이터를 지웁니다.

    - `never`, `no`, `0`

        캐시 파일이 존재하더라도 사용하지 않습니다.

    - `accumulate`

        기본적으로 사용되지 않는 데이터는 캐시 파일에서 제거됩니다. 이를 제거하지 않고 파일에 유지하려면 `accumulate`를 사용합니다.
- **--xlate-update**

    이 옵션은 필요하지 않은 경우에도 캐시 파일을 강제로 업데이트합니다.

# COMMAND LINE INTERFACE

배포판에 포함된 `xlate` 명령을 사용하면 명령줄에서 이 모듈을 쉽게 사용할 수 있습니다. 사용법은 `xlate` 매뉴얼 페이지를 참조하세요.

`xlate` 명령은 `--to-lang`, `--from-lang`, `--engine`, `--file`과 같은 GNU 스타일의 긴 옵션을 지원합니다. 사용 가능한 모든 옵션을 보려면 `xlate -h`를 사용하세요.

`xlate` 명령은 Docker 환경과 연동되므로 로컬에 아무것도 설치되어 있지 않더라도 Docker를 사용할 수 있으면 이용할 수 있습니다. `-D` 또는 `-C` 옵션을 사용하세요.

Docker 작업은 [App::dozo](https://metacpan.org/pod/App%3A%3Adozo)에서 처리하며, 이 명령은 독립적으로도 사용할 수 있습니다. `dozo` 명령은 컨테이너 설정을 유지하기 위한 `.dozorc` 구성 파일을 지원합니다.

또한 다양한 문서 스타일에 대한 makefile이 제공되므로 별도로 지정하지 않아도 다른 언어로 번역할 수 있습니다. `-M` 옵션을 사용하세요.

Docker와 `make` 옵션을 함께 사용하여 Docker 환경에서 `make`를 실행할 수도 있습니다.

`xlate -C`처럼 실행하면 현재 작업 중인 git 저장소가 마운트된 셸이 시작됩니다.

자세한 내용은 ["SEE ALSO"](#see-also) 섹션의 일본어 문서를 참조하세요.

# EMACS

Emacs 편집기에서 `xlate` 명령을 사용하려면 저장소에 포함된 `xlate.el` 파일을 로드하세요. `xlate-region` 함수는 지정된 영역을 번역합니다. 기본 언어는 `EN-US`이며, 접두 인수와 함께 함수를 호출하여 언어를 지정할 수 있습니다.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    DeepL 서비스의 인증 키를 설정하세요.

- OPENAI\_API\_KEY

    레거시 **gpty** 엔진에서 사용하는 OpenAI 인증 키입니다. `llm` 기반 엔진도 이 변수를 읽지만, `llm keys set openai`로 저장한 키도 사용할 수 있습니다.

- GREPLE\_XLATE\_CACHE

    기본 캐시 전략을 설정합니다(["CACHE OPTIONS"](#cache-options) 참조).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

사용하는 엔진에 맞는 명령줄 도구를 설치하세요. **terra**, **gpt5**, **gpt6** 엔진에는 `llm`, DeepL에는 `deepl`, 레거시 GPT 엔진에는 `gpty`을 설치합니다.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - xlate가 컨테이너 작업에 사용하는 범용 Docker 실행기

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    대상 텍스트 패턴에 대한 자세한 내용은 **greple** 매뉴얼을 참조하세요. 매칭 영역을 제한하려면 **--inside**, **--outside**, **--include**, **--exclude** 옵션을 사용하세요.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    `-Mupdate` 모듈을 사용하여 **greple** 명령의 결과로 파일을 수정할 수 있습니다.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    **sdif**을 사용하면 **-V** 옵션으로 충돌 마커 형식을 나란히 표시할 수 있습니다.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    **--xlate-stripe** 옵션으로 사용하는 Greple **stripe** 모듈입니다.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Docker 컨테이너 이미지입니다.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    `xlate` 스크립트와 [App::dozo](https://metacpan.org/pod/App%3A%3Adozo)에서 옵션 구문 분석에 사용하는 `getoptlong.sh` 라이브러리입니다.

- [https://llm.datasette.io/](https://llm.datasette.io/)

    **terra**, **gpt5**, **gpt6** 엔진에서 LLM 모델에 접근하는 데 사용하는 `llm` 명령입니다.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL Python 라이브러리 및 CLI 명령입니다.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Python 라이브러리

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI 명령줄 인터페이스

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    DeepL API로 필요한 부분만 번역하고 교체하는 Greple 모듈(일본어)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    DeepL API 모듈로 15개 언어의 문서 생성하기(일본어)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    DeepL API를 이용한 자동 번역 Docker 환경(일본어)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
