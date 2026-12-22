#!/usr/bin/env perl

# A file whose name D::A would refuse (1data.csv, a-b.csv, a SQLite .db) is read
# through a link in a folder of our own.  A symlink is not always possible: a
# Windows account without the privilege answers EPERM, and a Strawberry perl 5.28
# build dies with "The symlink function is unimplemented" (CPAN Testers, 0.027.0:
# 1data.csv, file.php.csv and every .db failed to open).  The link is made by
# DataSource::_alias_file, which falls back to a hard link and then a copy.
#
#   prove -l t/alias-file.t

use strict;
use warnings;

# The overrides must exist before DataSource is compiled, or its calls to
# symlink and link are the builtins.
our ($SYMLINK, $LINK);
BEGIN {
	*CORE::GLOBAL::symlink = sub { $SYMLINK ? $SYMLINK->(@_) : CORE::symlink($_[0], $_[1]) };
	*CORE::GLOBAL::link    = sub { $LINK    ? $LINK->(@_)    : CORE::link($_[0], $_[1]) };
}

use Test::Most;
use Test::Mojo;
use File::Temp qw(tempdir);
use Mojo::File;

my $t = Test::Mojo->new('Database::BI');	# before DataSource is used directly
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);

require Database::BI::Model::DataSource;
my $alias = \&Database::BI::Model::DataSource::_alias_file;

sub source {
	my $dir  = tempdir(CLEANUP => 1);
	my $path = Mojo::File->new($dir)->child('src.csv');
	$path->spew("a,b\n1,2\n");
	return ($dir, "$path");
}

subtest 'a symlink is used when it works' => sub {
	my ($dir, $src) = source();
	my $link = "$dir/alias.csv";
	local ($SYMLINK, $LINK) = (undef, sub { die 'not reached' });
	ok $alias->($src, $link), 'made';
	is(Mojo::File->new($link)->slurp, "a,b\n1,2\n", 'and reads as the source');
};

subtest 'a perl with no symlink (it dies) gets a hard link' => sub {
	my ($dir, $src) = source();
	my $link = "$dir/alias.csv";
	local $SYMLINK = sub { die "The symlink function is unimplemented at x line 1.\n" };
	local $LINK;
	my $before = $@ = 'caller error';
	ok $alias->($src, $link), 'made';
	is(Mojo::File->new($link)->slurp, "a,b\n1,2\n", 'and reads as the source');
	is $@, $before, 'the caller\'s $@ is as it was';
};

subtest 'neither link works, so the file is copied' => sub {
	my ($dir, $src) = source();
	my $link = "$dir/alias.csv";
	local $SYMLINK = sub { $! = 1; 0 };
	local $LINK    = sub { $! = 1; 0 };
	ok $alias->($src, $link), 'made';
	ok !-l $link, 'not a link';
	is(Mojo::File->new($link)->slurp, "a,b\n1,2\n", 'a copy of the source');
};

subtest 'nothing works, so it says so' => sub {
	my ($dir, $src) = source();
	local $SYMLINK = sub { 0 };
	local $LINK    = sub { 0 };
	ok !$alias->($src, "$dir/no-such-folder/alias.csv"), 'false';
	ok $!, 'with $! set';
};

subtest 'a file with an unsafe name opens when no symlink can be made' => sub {
	my $dir = tempdir(CLEANUP => 1);
	Mojo::File->new($dir)->child('1data.csv')->spew("name,score\nada,9\n");
	local $SYMLINK = sub { die "The symlink function is unimplemented at x line 1.\n" };
	local $LINK    = sub { 0 };
	my $res = $t->get_ok('/open?path=' . Mojo::Util::url_escape("$dir/1data.csv"))->tx->res;
	is $res->code, 200, '200 OK';
	like $res->body, qr/<td[^>]*>ada<\/td>/, 'the rows are there';
};

done_testing;
