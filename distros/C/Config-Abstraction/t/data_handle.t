#!/usr/bin/env perl

# data_handle: configuration carried in a program's __DATA__ section, plus
# regression tests for the parser extraction done in _load_config.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Needs;

BEGIN { use_ok('Config::Abstraction') }

# An in-memory handle behaves like \*DATA without needing a __DATA__ section
sub _handle
{
	my $text = $_[0];
	open(my $fh, '<', \$text) or die "Cannot open in-memory handle: $!";
	return $fh;
}

# Constructor warnings are expected in some subtests; collect rather than print
sub _quietly
{
	my $code = $_[0];
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $result = $code->();
	return ($result, \@warnings);
}

subtest 'YAML text in a handle' => sub {
	my $cfg = Config::Abstraction->new(
		config_dirs => [],
		data_handle => _handle("---\ndatabase:\n  host: dbhost\n  port: 5432\n"),
	);
	ok($cfg, 'object built from the handle alone');
	is($cfg->get('database.host'), 'dbhost', 'nested YAML key read');
	is($cfg->get('database.port'), 5432, 'second key read');
};

subtest 'JSON text in a handle' => sub {
	my $cfg = Config::Abstraction->new(
		config_dirs => [],
		data_handle => _handle('{"colour": {"name": "blue"}}'),
	);
	is($cfg->get('colour.name'), 'blue', 'JSON detected from content');
};

subtest 'INI text in a handle' => sub {
	my $cfg = Config::Abstraction->new(
		config_dirs => [],
		data_handle => _handle("[server]\nname = web1\n"),
	);
	is($cfg->get('server.name'), 'web1', 'INI detected from content');
};

subtest 'precedence: above data, below a file, an env var and argv' => sub {
	my $dir = tempdir(CLEANUP => 1);
	open(my $out, '>', File::Spec->catfile($dir, 'base.yaml')) or die $!;
	print {$out} "from_file: file\nshared: file\n";
	close $out;

	local $ENV{'APP_FROM_ENV'} = 'x';	# single segment: lands under APP, so use nesting
	local $ENV{'APP_ENVKEY__LEAF'} = 'env';
	my $cfg = Config::Abstraction->new(
		config_dirs => [$dir],
		data        => { from_data => 'data', shared => 'data', both => 'data' },
		data_handle => _handle("from_handle: handle\nshared: handle\nboth: handle\n"),
	);
	is($cfg->get('from_data'), 'data', 'data-only key survives');
	is($cfg->get('from_handle'), 'handle', 'handle-only key present');
	is($cfg->get('both'), 'handle', 'handle overrides data');
	is($cfg->get('shared'), 'file', 'file overrides handle');
	is($cfg->get('envkey.leaf'), 'env', 'environment still applies');
};

subtest 'explain_sources records the handle as a data source' => sub {
	my $cfg = Config::Abstraction->new(
		config_dirs => [],
		data_handle => _handle("mode: fast\n"),
	);
	my $explained = $cfg->explain_sources()->{'mode'};
	is($explained->{'value'}, 'fast', 'value reported');
	is($explained->{'sources'}[0]{'type'}, 'data', 'recorded as data');
	is($explained->{'sources'}[0]{'label'}, '__DATA__ section', 'labelled');
	is($cfg->prefer_data('mode'), 'fast', 'prefer_data sees it');
};

subtest 'reload() and lazy both see the text although the handle is spent' => sub {
	my $cfg = Config::Abstraction->new(
		config_dirs => [],
		lazy        => 1,
		data_handle => _handle("answer: 42\n"),
	);
	is($cfg->get('answer'), 42, 'lazy load reads the handle');
	$cfg->reload();
	is($cfg->get('answer'), 42, 'reload still has the text');
	is(scalar(@{$cfg->found()}), 0, 'a handle is not a file');
};

subtest 'bad input' => sub {
	throws_ok {
		Config::Abstraction->new(config_dirs => [], data_handle => 'not a handle');
	} qr/data_handle must be an open filehandle/, 'a string is refused';

	open(my $closed, '<', \'x: 1') or die $!;
	close $closed;
	throws_ok {
		Config::Abstraction->new(config_dirs => [], data_handle => $closed);
	} qr/data_handle must be an open filehandle/, 'a closed handle is refused';

	# Config::Auto accepts almost any text, so make the parsers find nothing
	my ($cfg, $warnings);
	{
		no warnings 'redefine';
		local *Config::Abstraction::_parse_unknown_file = sub { return };
		($cfg, $warnings) = _quietly(sub {
			Config::Abstraction->new(config_dirs => [], data => { k => 'v' }, data_handle => _handle("anything\n"));
		});
	}
	ok($cfg, 'construction survives text that is not configuration');
	is($cfg->get('k'), 'v', 'other sources still used');
	like(join('', @{$warnings}), qr/data_handle holds no usable configuration/, 'a warning is given');

	($cfg, $warnings) = _quietly(sub {
		Config::Abstraction->new(config_dirs => [], data => { k => 'v' }, data_handle => _handle("   \n\n"));
	});
	is(scalar(@{$warnings}), 0, 'blank text is silently ignored');
};

subtest 'real __DATA__ section' => sub {
	my $cfg = Config::Abstraction->new(config_dirs => [], data_handle => \*DATA);
	is($cfg->get('embedded.greeting'), 'hello', 'read from this file\'s own __DATA__');
};

# Regression: a parser result that is not a hash used to reach merge() and die
# under strict refs when other configuration was already present.
subtest 'plain-text config_file alongside data does not die' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'notes.txt');
	open(my $out, '>', $file) or die $!;
	print {$out} "just some words, nothing structured\n";
	close $out;

	my ($cfg) = _quietly(sub {
		Config::Abstraction->new(config_dirs => [''], config_file => $file, data => { k => 'v' });
	});
	ok($cfg, 'object built');
	is($cfg->get('k'), 'v', 'data survives');
};

subtest 'malformed XML config_file is skipped, not fatal' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'broken.xml');
	open(my $out, '>', $file) or die $!;
	print {$out} "<?xml version=\"1.0\"?><config><a>1</b>\n";
	close $out;

	my ($cfg) = _quietly(sub {
		Config::Abstraction->new(config_dirs => [''], config_file => $file, data => { k => 'v' });
	});
	ok($cfg, 'object built');
	is($cfg->get('k'), 'v', 'data survives a broken file');
};

# A document that declares an external entity, which must never be parsed
my $XXE_DOCUMENT = qq{<?xml version="1.0"?>\n<!DOCTYPE c [<!ENTITY x SYSTEM "file:///etc/passwd">]>\n<config><a>&x;</a></config>\n};

# Offer the document three ways, and expect it refused each time
sub _xxe_refused_everywhere
{
	my $label = $_[0];

	my $dir = tempdir(CLEANUP => 1);
	foreach my $name ('xxe.xml', 'base.xml') {
		open(my $out, '>', File::Spec->catfile($dir, $name)) or die $!;
		print {$out} $XXE_DOCUMENT;
		close $out;
	}

	my %offered = (
		'config_file' => sub { Config::Abstraction->new(config_dirs => [''], config_file => File::Spec->catfile($dir, 'xxe.xml'), data => { k => 'v' }) },
		'base.xml'    => sub { Config::Abstraction->new(config_dirs => [$dir], data => { k => 'v' }) },
		'data_handle' => sub { Config::Abstraction->new(config_dirs => [], data_handle => _handle($XXE_DOCUMENT), data => { k => 'v' }) },
	);
	foreach my $how (sort keys %offered) {
		my ($cfg, $warnings) = _quietly($offered{$how});
		like(join('', @{$warnings}), qr/external entity/, "$label: $how: entity declaration warned about");
		ok(defined($cfg) && !defined($cfg->get('a')), "$label: $how: entity content never loaded");
	}
	return;
}

subtest 'external entity is refused, with XML::Simple' => sub {
	test_needs 'XML::Simple';
	_xxe_refused_everywhere('XML::Simple');
};

subtest 'external entity is refused, with only XML::PP' => sub {
	test_needs 'XML::PP';
	test_needs 'Test::Without::Module';

	# XML::Simple may already be loaded by an earlier subtest; make it unloadable
	local %INC = %INC;
	delete $INC{'XML/Simple.pm'};
	Test::Without::Module->import('XML::Simple');
	_xxe_refused_everywhere('XML::PP');
	Test::Without::Module->unimport('XML::Simple');
};

done_testing();

__DATA__
embedded:
  greeting: hello
