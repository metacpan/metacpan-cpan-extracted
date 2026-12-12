# Table of Contents

* [README](#readme)
* [Installation](#installation)
  * [From CPAN](#from-cpan)
  * [Optional dependencies](#optional-dependencies)
  * [Building from source](#building-from-source)
* [Usage](#usage)
* [Markdown Directives](#markdown-directives)
  * [&#64;TOC&#64;](#toc)
  * [&#64;TOC_BACK(optional text)&#64;](#toc_backoptional-text)
  * [&#64;TOC_TITLE&#64;](#toc_title)
  * [&#64;DATE(format)&#64;](#dateformat)
  * [&#64;GIT_EMAIL&#64; and &#64;GIT_USER&#64;](#git_email-and-git_user)
  * [Excluding headings from the table of contents](#excluding-headings-from-the-table-of-contents)
* [POD Conversion](#pod-conversion)
* [Rendering HTML](#rendering-html)
* [Using a Makefile](#using-a-makefile)
* [Perl API](#perl-api)
* [License](#license)

__Updated 2026-12-11__ by Rob Lauer <rclauer@gmail.com>

# README

Markdown::Render is a lightweight documentation processing toolkit for
Perl developers. It began as a utility for adding a table of contents to
Markdown documents and has evolved into a library and command-line tool
for three independent operations:

- Enrich Markdown with a table of contents, internal links, dates and
  Git author metadata.
- Convert Perl POD to Markdown using compatible internal link anchors.
- Render Markdown as HTML using the [GitHub Markdown API](https://docs.github.com/en/rest/markdown)
  or [Text::Markdown::Discount](https://metacpan.org/pod/Text::Markdown::Discount).

Use these operations independently or combine them in a documentation
build. Markdown processing and POD conversion do not require access to
GitHub.

This README is itself generated from a Markdown template using
`markdown-render`.

# Installation

## From CPAN

```shell
cpanm Markdown::Render
```

The distribution metadata specifies the required Perl modules; your CPAN
installer can install them for you.

## Optional dependencies

Install `Pod::Markdown` if you want to convert POD to Markdown:

```shell
cpanm Pod::Markdown
```

Install `Text::Markdown::Discount` if you want to render HTML locally:

```shell
cpanm Text::Markdown::Discount
```

The default HTML engine uses GitHub's API and requires network access
and working HTTPS support. Neither optional rendering nor POD conversion
modules are required for Markdown directive interpolation.

## Building from source

```shell
git clone https://github.com/rlauer6/markdown-utils.git
cd markdown-utils
make && make cpan
cpanm cpan/Markdown-Render-*.tar.gz
```

The project uses CPAN::Maker::Bootstrapper to build its distribution.
Consult the project's build files for the current development prerequisites.

[Back to Top](#table-of-contents)

# Usage

The command-line interface accepts a filename or reads from standard input.
By default it interpolates directives and writes Markdown to standard output.

```shell
markdown-render README.md.in > README.md
markdown-render --pod lib/My/Module.pm > README.md
markdown-render --render README.md > README.html
markdown-render --both README.md.in > README.html
```

The `--pod` option selects the input format; `--render` and `--both`
select the processing and output operations.

| Option | Description |
|--------|-------------|
| `--pod` | Convert POD input to Markdown before processing. |
| `-r`, `--render` | Render HTML without directive interpolation. |
| `-b`, `--both` | Interpolate directives and render HTML. |
| `--engine` | `github` (default) or `text_markdown`. |
| `--mode` | GitHub API mode: `markdown` (default) or `gfm`. |
| `--infile` | Input filename instead of a positional argument. |
| `--outfile` | Write to a file instead of standard output. |
| `--title` | Custom table of contents title; also used as the HTML title when supplied. |
| `--no-title` | Omit the table of contents heading. |
| `--css` | Use a custom stylesheet URL. |
| `-N`, `--nocss` | Omit the stylesheet link. |
| `-B`, `--body` | Include the HTML document wrapper (default). |
| `--nobody` | Omit the HTML document wrapper. |
| `-R`, `--raw` | Return the engine's HTML without anchor postprocessing or a document wrapper. |
| `-h`, `--help` | Display usage information. |
| `--version` | Display the version. |

[Back to Top](#table-of-contents)

# Markdown Directives

Place directives in your Markdown template and run `markdown-render` to
produce the final document. Directives inside fenced code blocks are
preserved, so you can document the directives themselves.

## &#64;TOC&#64;

Place this directive at the beginning of a line where the table of contents
should appear. ATX headings (headings beginning with hash characters)
outside fenced code blocks are included in the table of contents.

```markdown
@TOC@

# Introduction

## Getting Started

# Examples
```

## &#64;TOC_BACK(optional text)&#64;

Insert a link back to the table of contents. The default link text is
"Back to Table of Contents". Supply your own text if desired:

```markdown
@TOC_BACK@
@TOC_BACK(Back to Index)@
```

## &#64;TOC_TITLE&#64;

Insert the configured table of contents title. The generated table of
contents uses this directive for its heading.

Use `--title` to customize the title, or `--no-title` to omit the generated
heading. If you omit the heading, provide a corresponding anchor yourself
before using back-to-TOC links.

## &#64;DATE(format)&#64;

Insert the current date. The optional format string is passed to
`Date::Format::time2str`; the default is `%Y-%m-%d`.

```markdown
@DATE@
@DATE(%Y-%m-%d)@
```

See `perldoc Date::Format` for supported format strings.

## &#64;GIT_EMAIL&#64; and &#64;GIT_USER&#64;

Insert the Git email address and user name. The CLI reads `.git/config`
in the current directory and `.gitconfig` in the user's home directory.
Repository-local values take precedence over global values for each field.
This is not a complete implementation of Git's configuration hierarchy.

```shell
git config --local user.name "Fred Flintstone"
git config --local user.email "fflintstone@bedrock.org"
```

For example, the metadata line at the top of this README is generated from:

```markdown
__Updated @DATE(%Y-%m-%d)@__ by @GIT_USER@ <@GIT_EMAIL@>
```

If no configured value is found, the renderer supplies placeholder values.

## Excluding headings from the table of contents

Prefix a heading with an exclamation mark to exclude it from the table of
contents. The exclamation mark is removed during directive interpolation.

```markdown
!# Heading not included in the TOC
```

[Back to Top](#table-of-contents)

# POD Conversion

Generate a README directly from the POD in a Perl module:

```shell
markdown-render --pod lib/My/Module.pm > README.md
```

The converter uses `Pod::Markdown` with a custom fragment normalization
callback. For example, a POD heading and internal link such as:

```pod
=head1 F<project.mk>

See L</project.mk>.
```

produce a Markdown heading and a link to `#projectmk`, rather than
`#project-mk`.

The same normalization method is used for generated TOC links,
back-to-TOC links and generated HTML anchors. It lowercases heading text,
decodes HTML entities, removes punctuation other than underscores and
hyphens, and converts whitespace to hyphens.

POD links to list items may not have corresponding Markdown anchors.
Prefer links to headings when writing POD intended for Markdown output.
Duplicate heading names are not automatically disambiguated.

[Back to Top](#table-of-contents)

# Rendering HTML

Render an existing Markdown document using the default GitHub engine:

```shell
markdown-render --render README.md > README.html
```

Or render locally with Text::Markdown::Discount:

```shell
markdown-render --render --engine text_markdown README.md > README.html
```

If the local engine is unavailable, the module warns and falls back to
GitHub's API. Install the local engine if offline rendering is required.

The renderer postprocesses recognized heading and permalink markup to
make local fragment links work in standalone HTML. Use `--raw` to bypass
that processing, or `--nobody` to obtain a postprocessed HTML fragment.
A default stylesheet is included in wrapped HTML output unless disabled.

Anchor generation and fence recognition cover common documentation
patterns, not every possible Markdown or HTML construct. In particular,
complex inline heading markup and nested block structures may require
manual attention.

[Back to Top](#table-of-contents)

# Using a Makefile

Keep the documentation source separate from its generated output. A
Makefile can regenerate Markdown and HTML when the template changes:

```makefile
MARKDOWN_RENDER ?= markdown-render

.PHONY: all markdown html clean

all: markdown html

markdown: README.md

html: README.html

README.md: README.md.in
	$(MARKDOWN_RENDER) $< > $@

README.html: README.md
	$(MARKDOWN_RENDER) --render $< > $@

clean:
	rm -f README.md README.html
```

Run `make markdown` before committing the generated README, or `make html`
to produce an HTML preview. If the source is POD instead of a Markdown
template, use `--pod` in the Markdown generation recipe.

[Back to Top](#table-of-contents)

# Perl API

The same operations are available to Perl applications:

```perl
use Markdown::Render;

my $md = Markdown::Render->new( infile => 'README.md.in' );

$md->finalize_markdown;

my $markdown = $md->get_markdown;

$md->render_markdown;
$md->print_html( body => 1 );
```

Convert POD without creating a renderer object:

```perl
my $markdown = Markdown::Render->pod_to_markdown('module.pod');
my $anchor   = Markdown::Render->normalize_anchor('project.mk');
```

See `perldoc Markdown::Render` and `perldoc Markdown::Render::CLI` for
the full API and command-line documentation.

[Back to Top](#table-of-contents)

# License

This software is licensed under the same terms as Perl.

[Back to Top](#table-of-contents)
