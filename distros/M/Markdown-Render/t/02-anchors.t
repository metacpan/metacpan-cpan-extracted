use strict;
use warnings;

use Test::More;
use Markdown::Render;

subtest 'normalize heading text' => sub {
  for my $case (
    [ 'What Belongs in `project.mk`', 'what-belongs-in-projectmk' ],
    [ 'DARKPAN_REQUIRES', 'darkpan_requires' ],
    [ 'A &amp; B', 'a--b' ],
    [ '  A/B: C  ', 'ab-c' ],
    [ 'A &#46; B', 'a--b' ],
  ) {
    is( Markdown::Render->normalize_anchor( $case->[0] ), $case->[1], $case->[0] );
  }
};

subtest 'consistent anchors' => sub {
  my $md = Markdown::Render->new(
    title    => 'Contents: project.mk',
    markdown => "\@TOC\@\n## What Belongs in `project.mk`\n\@TOC_BACK\@\n",
  );

  $md->finalize_markdown;

  like( $md->get_markdown, qr/\(#what-belongs-in-projectmk\)/xsm, 'TOC link' );
  like( $md->get_markdown, qr/\(#contents-projectmk\)/xsm, 'back link' );

  $md->fix_anchors( qq{<h2>What Belongs in <code>project.mk</code></h2>\n} );

  like( $md->get_html, qr/id="what-belongs-in-projectmk"/xsm, 'HTML anchor' );
  like( $md->get_html, qr/<code>project[.]mk<\/code>/xsm, 'HTML markup preserved' );
};

done_testing;

1;
