#!/usr/bin/env perl

# The dashboard's script is in static files (public/js), not in the page, so it
# can be run here and not only in a browser.  The Content-Security-Policy
# allows a script from 'self', so nothing is lost: only what needs the page's
# own values (the filters, the left source) still comes through the page, as
# data.
#
#   prove -l t/js-dashboard.t
#
# Needs node; without it the checks that run script are skipped.

use strict;
use warnings;

use File::Temp qw(tempdir);
use Mojo::File qw(path);
use Mojo::JSON qw(encode_json decode_json to_json);
use Test::Most;
use Test::Mojo;
use Database::BI::Util qw(parse_number date_text_key);

my $node = do {
	my ($found) = grep { -x $_ } map { "$_/node" } split /:/, $ENV{PATH} // '';
	$found;
};

# Windows gives the folders back with backslashes
my @files = sort map { $_->to_string =~ s{\\}{/}gr } @{ path('public/js')->list_tree->to_array };
my @dashboard = grep { m{/dashboard/} } @files;

subtest 'the files are there and the page loads each one, in order' => sub {
	ok scalar(@dashboard) > 25, 'one file for each part of the page' or diag scalar @dashboard;
	my $tt = path('templates/web/en/dashboard.html.tt')->slurp;
	my @loaded = $tt =~ m{src="/js/dashboard/([^"?]+)\?v=}g;
	is_deeply [ sort @loaded ], [ sort map { m{([^/]+)\z} } @dashboard ], 'every file is loaded, and every load is a file';
	my @order = grep { !/^17b/ && !/^3[01]-/ } @loaded;
	is_deeply \@order, [ sort @order ], 'in the order they were in the page';
	like $tt, qr{src="/js/parse_accounting\.js\?v=.*?src="/js/dashboard/00-values\.js\?v=.*?src="/js/dashboard/01-core\.js}s,
		'the number reader comes before what uses it';
	unlike $tt, qr/lspec\s*=\s*'\[%/, 'no template value is written into a script';
	my @inline = $tt =~ m{<script nonce="\[% csp_nonce \| html %\]">(.*?)</script>}gs;
	is scalar(@inline), 1, 'one inline script is left' or diag scalar @inline;
	like $inline[0], qr/\Awindow\.__biFilters = \[% filters_json %\];\z/, 'and it only hands the filters over as data';
};

subtest 'the files follow the code conventions' => sub {
	for my $f (@files) {
		my $text = path($f)->slurp;
		ok($text !~ /[^\x00-\x7F]/, "$f is ASCII only");
		ok($text !~ /\[%[-+~]?\s/, "$f has no template tag");
		ok($text =~ /\n\z/, "$f ends with a newline");
	}
};

subtest 'the files are served, and the policy allows them' => sub {
	my $t = Test::Mojo->new('Database::BI');
	$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
	for my $f ('/js/parse_accounting.js', '/js/dashboard/00-values.js', '/js/dashboard/01-core.js') {
		$t->get_ok($f)->status_is(200)->content_type_like(qr{javascript}, "$f is script");
	}
	# The policy is on the page, which is what loads them.
	$t->get_ok('/');
	my $csp = $t->tx->res->headers->content_security_policy // '';
	like $csp, qr/script-src[^;]*'self'/, 'script-src names self';
};

SKIP: {
	skip 'node is not installed', 5 unless $node;

	subtest 'every file is valid script' => sub {
		for my $f (@files) {
			system($node, '--check', $f);
			is $? >> 8, 0, $f;
		}
	};

	my $dir = tempdir(CLEANUP => 1);
	# Runs the given files in one fresh context, as the page's script tags do, then
	# the expression, and prints what it gives as JSON.
	my $run = sub {
		my ($expr, @load) = @_;
		my $driver = path($dir)->child('driver.js');
		$driver->spew(<<'JS');
const fs = require('fs'), vm = require('vm');
const args = JSON.parse(process.argv[2]);
const ctx = vm.createContext({});
for (const f of args.load) vm.runInContext(fs.readFileSync(f, 'utf8'), ctx, { filename: f });
process.stdout.write(JSON.stringify(vm.runInContext(args.expr, ctx)));
JS
		my $json = encode_json({ expr => $expr, load => \@load });
		open my $fh, '-|', $node, "$driver", $json or die "node: $!";
		my $out = do { local $/; <$fh> };
		close $fh;
		return decode_json($out // 'null');
	};

	subtest 'parseAccounting reads a number as the server does' => sub {
		my @cells = ('1,234.56', '(5)', '$1,000', '45%', 'USD 7', '7 EUR', 'T27', 'CT4', '2026-09-09',
			'', ' 12 ', '-3', '1e3', '1.', 'abc', '(1,234.56)', "\x{a3}9");
		my $got = $run->('[' . join(',', map { to_json([$_]) =~ s/\A\[|\]\z//gr } @cells) . '].map(function (v) { var n = parseAccounting(v); return isNaN(n) ? null : n; })',
			'public/js/parse_accounting.js');
		for my $i (0 .. $#cells) {
			my $want = parse_number($cells[$i]);
			is $got->[$i], $want, "'$cells[$i]' is " . ($want // 'not a number');
		}
	};

	subtest 'biDateKey and biIsDateText read the date shapes the server does' => sub {
		my @cells = ('2026-11-06', '5/2/2026', '15-Jan-2026', '5-feb-2026', '15-Foo-2026', 'Jan 15', '', '2026-11-06T09:15');
		my $list = '[' . join(',', map { to_json([$_]) =~ s/\A\[|\]\z//gr } @cells) . ']';
		for my $first (1, 0) {
			my $got = $run->("$list.map(function (v) { return biDateKey(v, $first); })",
				'public/js/parse_accounting.js', 'public/js/dashboard/00-values.js');
			for my $i (0 .. $#cells) {
				my $want = date_text_key($cells[$i], $first);
				is $got->[$i], $want, "'$cells[$i]', month first $first";
			}
		}
		my $is = $run->("$list.map(biIsDateText)", 'public/js/parse_accounting.js', 'public/js/dashboard/00-values.js');
		is_deeply [ map { $_ ? 1 : 0 } @$is ], [ map { defined date_text_key($_, 1) ? 1 : 0 } @cells ], 'and biIsDateText agrees on which are dates'
			or diag explain $is;
	};

	subtest 'biPageSpec reads the left source the page carries' => sub {
		my ($fn) = path('public/js/dashboard/01-core.js')->slurp =~ /(function biPageSpec\(\) \{.*?\n\})/s;
		ok($fn, 'the function is in the core script') or return;
		my $file = path($dir)->child('page-spec.js');
		$file->spew($fn);
		for my $case ([ 'table:sales', 'table:sales' ], [ 'path:/a&b.csv', 'path:/a&b.csv' ], [ undef, '' ]) {
			my ($attr, $want) = @$case;
			my $stub = 'var document = { getElementById: function (id) { return id === "bi-page" '
				. (defined $attr ? '? { getAttribute: function () { return ' . to_json($attr) . '; } } : null' : '? null : null') . '; } };';
			my $prefix = path($dir)->child('stub.js');
			$prefix->spew($stub);
			is $run->('biPageSpec()', $prefix->to_string, $file->to_string), $want, defined $attr ? "reads $attr" : 'an absent element is no source';
		}
	};

	subtest 'biValueComparator orders a column as the table does' => sub {
		my @load = ('public/js/parse_accounting.js', 'public/js/dashboard/00-values.js');
		my $sort = sub {
			my ($values, $asc) = @_;
			my $v = to_json($values);
			return $run->("(function () { var v = $v; return v.slice().sort(biValueComparator(v, " . ($asc ? 'true' : 'false') . ')); }())', @load);
		};
		is_deeply $sort->([ '12/25/2025', '1/2/2026', '2/1/2025', '' ], 1), [ '', '2/1/2025', '12/25/2025', '1/2/2026' ], 'dates, month first';
		is_deeply $sort->([ '25/12/2025', '1/2/2026', '2/1/2025' ], 1), [ '2/1/2025', '25/12/2025', '1/2/2026' ], 'a day past 12 makes them day first';
		is_deeply $sort->([ '9', '10', '(5)', '$1,000', '' ], 1), [ '', '(5)', '9', '10', '$1,000' ], 'numbers as numbers';
		is_deeply $sort->([ 'track 10', 'Track 2', 'Apple', "\x{c9}clair" ], 1), [ 'Apple', "\x{c9}clair", 'Track 2', 'track 10' ], 'text with digits as numbers, case ignored';
		is_deeply $sort->([ '9', '10', '2' ], 0), [ '10', '9', '2' ], 'and the other way';
	};
}

done_testing;
