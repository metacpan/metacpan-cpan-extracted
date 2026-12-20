use strict;
use warnings;
use utf8;

use Test::More;

use Text::MultiMarkdown7::XS qw(multimarkdown7);

subtest 'basic HTML' => sub {
	my $text = qq{# Title\n\nSome *emph* and "quotes".\n};
	my $html = multimarkdown7( $text );
	like( $html, qr{<h1 id="title">Title</h1>}, 'heading with an id' );
	like( $html, qr{<em>emph</em>}, 'emphasis' );
	like( $html, qr{&#8220;quotes&#8221;}, 'English smart quotes by default' );
	unlike( $html, qr{<html}, 'a snippet without metadata' );
	is( multimarkdown7( $text, { format => 'html' } ), $html, 'html is the default format' );
	};

subtest 'Unicode' => sub {
	my $text = "caf\x{e9} \x{2603}";
	my $html = multimarkdown7( $text );
	like( $html, qr/\Q$text\E/, 'non-ASCII characters come back as characters' );
	ok( utf8::is_utf8( $html ), 'the result is a character string' );
	};

subtest 'footnotes' => sub {
	my $text = "Text.[^1]\n\n[^1]: A note.\n";
	like( multimarkdown7( $text ), qr/class="footnote"/, 'footnotes by default' );
	unlike( multimarkdown7( $text, { compatibility => 1 } ), qr/class="footnote"/,
		'no footnotes in compatibility mode' );
	};

subtest 'document' => sub {
	my $plain    = "Hello\n";
	my $metadata = "Title: Doc\n\nHello\n";
	like( multimarkdown7( $plain, { document => 'complete' } ), qr/\A<!DOCTYPE html>/,
		'complete forces a full document' );
	like( multimarkdown7( $metadata ), qr/<html/,
		'auto makes a full document when there is metadata' );
	unlike( multimarkdown7( $metadata, { document => 'snippet' } ), qr/<html/,
		'snippet forces a fragment even with metadata' );
	is( multimarkdown7( $metadata, { document => 'auto' } ), multimarkdown7( $metadata ),
		'auto is the default' );
	};

subtest 'quotes' => sub {
	# double open, double close, single open, single close
	my %styles = (
		english           => [ '&#8220;', '&#8221;', '&#8216;', '&#8217;' ],
		dutch             => [ '&#8222;', '&#8221;', '&#8216;', '&#8217;' ],
		french            => [ '&#171;',  '&#187;',  '&#39;',   '&#8217;' ],
		german            => [ '&#8222;', '&#8220;', '&#8218;', '&#8216;' ],
		german_guillemets => [ '&#187;',  '&#171;',  '&#8250;', '&#8249;' ],
		spanish           => [ '&#171;',  '&#187;',  '&#8216;', '&#8217;' ],
		swedish           => [ '&#8221;', '&#8221;', '&#8217;', '&#8217;' ],
		);
	foreach my $style ( sort keys %styles ) {
		my( $d_open, $d_close, $s_open, $s_close ) = @{ $styles{$style} };
		like( multimarkdown7( q{"double" and 'single'}, { quotes => $style } ),
			qr/\Q${d_open}double${d_close} and ${s_open}single${s_close}\E/, $style );
		}
	};

subtest 'language' => sub {
	# the footnote link title, the return link title
	my %titles = (
		en => [ 'see footnote',             'return to body' ],
		es => [ 'Ver nota a pie de página', 'Regresar al texto' ],
		de => [ 'Siehe Fußnote',            'Zum Haupttext' ],
		fr => [ 'Voir note de bas de page', 'Retour au texte principal' ],
		nl => [ 'Zie vootnot',              'Ga terug naar tekstlichaam' ],
		sv => [ 'Se fotnot',                'Återgå till textkroppen' ],
		he => [ 'ראה/י הערה',               'חזור/י לגוף הטקסט' ],
		);
	my $text = "Text.[^1]\n\n[^1]: A note.\n";
	foreach my $language ( sort keys %titles ) {
		my( $see, $return ) = @{ $titles{$language} };
		my $html = multimarkdown7( $text, { language => $language } );
		like( $html, qr/title="\Q$see\E"/,    "$language footnote link" );
		like( $html, qr/title="\Q$return\E"/, "$language return link" );
		}
	};

subtest 'critic' => sub {
	my $insert = 'a {++b++} c';
	my $delete = 'a {--b--} c';
	like( multimarkdown7( $insert ), qr{<p>a <ins>b</ins> c</p>},
		'an insertion is marked up by default' );
	like( multimarkdown7( $delete ), qr{<p>a <del>b</del> c</p>},
		'a deletion is marked up by default' );
	like( multimarkdown7( $insert, { critic => 'accept' } ), qr{<p>a b c</p>},
		'accept takes the insertion' );
	is( multimarkdown7( $insert, { format => 'mmd', critic => 'reject' } ), 'a  c',
		'reject drops the insertion' );
	is( multimarkdown7( $delete, { format => 'mmd', critic => 'accept' } ), 'a  c',
		'accept takes the deletion' );
	is( multimarkdown7( $delete, { format => 'mmd', critic => 'reject' } ), 'a b c',
		'reject keeps the deleted text' );
	};

subtest 'random ids' => sub {
	my $text = "# Title\n\nText.[^1]\n\n[^1]: A note.\n";

	my $plain = multimarkdown7( $text );
	like( $plain, qr{<h1 id="title">Title</h1>}, 'the header id comes from its text by default' );
	like( $plain, qr/id="fnref:1"/, 'the footnote id is its number by default' );

	like( multimarkdown7( $text, { random_header_ids => 1 } ), qr{<h1 id="\d+">Title</h1>},
		'random_header_ids makes a numeric header id' );

	# A random id could be 1, so look at several conversions.
	my @html = map { multimarkdown7( $text, { random_note_ids => 1 } ) } 1 .. 5;
	my @ids  = map { /id="fnref:(\d+)"/ ? $1 : () } @html;
	is( scalar @ids, 5, 'every conversion has a footnote reference id' );
	ok( ( grep { $_ != 1 } @ids ), 'random_note_ids changes the footnote reference id' );
	like( $html[0], qr/href="#fnref:$ids[0]"/, 'the return link uses the same id' );
	};

subtest 'mmd format' => sub {
	my $text = "# Title\n\nSome *emph*.\n";
	is( multimarkdown7( $text, { format => 'mmd' } ), $text,
		'mmd returns the source unchanged' );
	};

subtest 'empty input' => sub {
	my $html = multimarkdown7( '' );
	ok( defined $html, 'empty text converts to a defined value' );
	};

subtest 'NUL characters' => sub {
	my $text  = qq{[a](/u "t\0} . 'B' x 500 . qq{")};
	my $title = "t\x{FFFD}" . 'B' x 500;
	like( multimarkdown7( $text ), qr/title="\Q$title\E"/,
		'a NUL in a link title becomes U+FFFD' );

	like( multimarkdown7( "a\0b *c*" ), qr{\A<p>a\x{FFFD}b <em>c</em></p>\s*\z},
		'a NUL in a paragraph becomes U+FFFD' );
	};

done_testing();
