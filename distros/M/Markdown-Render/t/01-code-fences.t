#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use Markdown::Render;

my $markdown = <<'MARKDOWN';
@TOC@

## Visible

````markdown
### Hidden one
```
@TOC_BACK@
```` not a closing fence
### Hidden two
````

~~~text
### Hidden three
@TOC_BACK@
```
~~~~

```perl
# Hidden four
@TOC_BACK@
```

## Also visible
@TOC_BACK@
MARKDOWN

my $md = Markdown::Render->new( markdown => $markdown );

my $toc = $md->create_toc;
like( $toc, qr/\[Visible\]\(\#visible\)/, 'visible heading' );
like( $toc, qr/\[Also visible\]\(\#also-visible\)/, 'heading after fences' );
unlike( $toc, qr/Hidden/, 'no fenced headings in TOC' );

$md->finalize_markdown;
my $result = $md->get_markdown;
my @markers = $result =~ /\@TOC_BACK\@/g;
is( scalar @markers, 3, 'fenced directives preserved' );
like( $result, qr/\[Back to Table of Contents\]\(\#table-of-contents\)\s*\z/, 'directive after fences expanded' );

done_testing;

1;
