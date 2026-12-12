use strict;
use warnings;

use Test::More;
use Markdown::Render;

my $md = Markdown::Render->new;

subtest 'heading markup and attributes' => sub {
  my $html = qq{<h2 class="heading-element">What Belongs in <code>project.mk</code></h2>\n};
  my $expected = qq{<a id="what-belongs-in-projectmk" class="anchor" href="#what-belongs-in-projectmk"></a>$html};

  is( $md->fix_anchors($html)->get_html, $expected, 'heading attributes preserved' );
  is( $md->fix_anchors($expected)->get_html, $expected, 'second pass is harmless' );

  $html = qq{<h2 id="custom">Heading</h2>\n};
  is( $md->fix_anchors($html)->get_html, $html, 'explicit ID preserved' );
};

subtest 'GitHub heading wrapper' => sub {
  my $heading = qq{<h2 class="heading-element">What Belongs in <code>project.mk</code></h2>};
  my $html = qq{<div class="markdown-heading">$heading<a id="user-content-old" class="anchor" href="#old"><span></span></a></div>\n};
  my $expected = qq{<a id="what-belongs-in-projectmk" class="anchor" href="#what-belongs-in-projectmk"></a>$heading\n};

  is( $md->fix_anchors($html)->get_html, $expected, 'wrapper replaced without losing markup' );
};

subtest 'GitHub fragment links' => sub {
  my $html = qq{<a id="user-content-projectmk" href="#user-content-%60projectmk%60">local</a>\n};
  $html .= qq{<a href="https://example.com/#user-content-%60projectmk%60">external</a>\n};
  $html .= qq{<a data-href="#user-content-other" href="#other">other</a>\n};
  my $expected = qq{<a id="projectmk" href="#projectmk">local</a>\n};
  $expected .= qq{<a href="https://example.com/#user-content-%60projectmk%60">external</a>\n};
  $expected .= qq{<a data-href="#user-content-other" href="#other">other</a>\n};

  is( $md->fix_github_html($html)->get_html, $expected, 'only local attributes rewritten' );
};

done_testing;

1;
