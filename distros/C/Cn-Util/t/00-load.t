#!/usr/bin/env perl
# Compile-load the module, confirm ':all' exports every advertised symbol, and
# check what `use Cn::Util` installs besides: p() and np(), and autodie.
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Capture::Tiny 'capture';
use File::Spec;
use File::Temp 'tempdir';

BEGIN { use_ok('Cn::Util', ':all') or BAIL_OUT('Cn::Util failed to compile') }

my @exported = qw(
	dir execute file2string format_commas
	json_file_to_ref random_key random_value ref_to_json_file
	st structure
);

for my $sym (@exported) {
	ok( main->can($sym), "exported: $sym" );
}

# @EXPORT_OK and this list must not drift apart in either direction.
is_deeply( [sort @Cn::Util::EXPORT_OK], [sort @exported],
	'@EXPORT_OK matches the list checked above' );

# p() and np() are installed into the caller's package by Cn::Util as lazy
# stubs that pull in DDP on first call, so scripts get them without a `use DDP`
# of their own.
ok( main->can('p'),  'p() is available in main::' );
ok( main->can('np'), 'np() is available in main::' );
ok( !$INC{'DDP.pm'}, 'DDP is not loaded until p()/np() is actually called' );

# A package other than main gets them too, and a p() it already has is kept.
# Util.pm, which this module was before it was Cn::Util, compiled its stubs
# into main:: alone, whoever loaded it.
{
	package Some::Caller;
	sub p { return 'own p' }
	Cn::Util->import;
}
ok( Some::Caller->can('np'), 'np() is installed into a package other than main' );
is( Some::Caller::p(), 'own p', 'a p() the caller already had is not replaced' );

{
	my @data = ('first', 'second');
	my ($out) = capture { main::p(@data) };
	like( $out, qr/first.*second/s, 'the p() stub prints through DDP on first call' );
	ok( $INC{'DDP.pm'}, 'calling p() loaded DDP' );

	# DDP->import() exports p() as well as np(), and used to replace the p()
	# that Some::Caller had of its own when its np() stub loaded DDP.  The
	# stub was installed at run time, so its prototype does not apply to this
	# call, and the array is passed as the reference the prototype would make.
	like( Some::Caller::np(\@data), qr/first.*second/s, 'the np() stub loads DDP into another package' );
	is( Some::Caller::p(), 'own p', 'loading DDP through np() leaves the caller\'s own p() alone' );
}

# A p() called again after DDP failed to load dies again.  It used to call
# itself forever, because the package was marked loaded before the load was
# tried.  The child script hides DDP behind an @INC hook, so it needs a fresh
# perl, and an alarm turns a regression into a failure rather than a hang.
{
	my $tmp = tempdir(CLEANUP => 1);
	my $script = File::Spec->catfile($tmp, 'noddp.pl');
	open my $fh, '>', $script or die "$script: $!";
	print $fh <<'END';
BEGIN { unshift @INC, sub { die "no DDP here\n" if $_[1] eq 'DDP.pm'; return } }
use Cn::Util;
$SIG{ALRM} = sub { print "hung\n"; exit 1 };
alarm 10;
my @x = (1);
for my $try (1, 2) { eval { p(@x) }; print "try $try: ", ($@ ? 'died' : 'returned'), "\n" }
END
	close $fh or die "$script: $!";
	my ($out) = capture {
		system($^X, (map { "-I$_" } grep { !ref } @INC), $script);
	};
	is( $out, "try 1: died\ntry 2: died\n", 'p() dies again, rather than hanging, after DDP failed to load' );
}

# autodie reaches the file that said `use Cn::Util`: a bare open of a missing
# file dies there rather than returning false.  It is checked in a script of
# its own because autodie is lexical, and the `use` above is compiled by
# use_ok() inside a string eval, so this file is outside its scope.  The
# script is run with the list form of system() and given its paths in @ARGV,
# so no shell ever reads them.
{
	my $tmp = tempdir(CLEANUP => 1);
	my $script  = File::Spec->catfile($tmp, 'autodie.pl');
	my $missing = File::Spec->catfile($tmp, 'missing.txt');
	open my $fh, '>', $script or die "$script: $!";
	print $fh "use Cn::Util;\nopen my \$fh, '<', \$ARGV[0];\nprint qq{open returned\\n};\n";
	close $fh or die "$script: $!";
	my ($out, $err, $exit) = capture {
		system($^X, (map { "-I$_" } grep { !ref } @INC), $script, $missing);
	};
	isnt( $exit, 0, 'autodie is in effect in the file that used Cn::Util' );
	like( $err, qr/\Q$missing\E/, 'the autodie error names the file' );
	unlike( $out, qr/open returned/, 'the open did not return' );
}

# A path cannot be quoted in a #line directive, which carried it up to 0.0243:
# with a '"' in it the script silently got no autodie, and after a newline the
# rest of the name was compiled as perl.  Neither character is allowed in a
# Windows file name.
SKIP: {
	skip 'Windows allows neither " nor a newline in a file name', 2 if $^O eq 'MSWin32';
	my $tmp = tempdir(CLEANUP => 1);
	my $missing = File::Spec->catfile($tmp, 'missing.txt');
	for my $case ([ 'a double quote' => 'q"d.pl' ], [ 'a newline' => "n\n; die 'compiled'; #.pl" ]) {
		my ($what, $name) = @$case;
		my $script = File::Spec->catfile($tmp, $name);
		open my $fh, '>', $script or die "$script: $!";
		print $fh "use Cn::Util;\nopen my \$fh, '<', \$ARGV[0];\nprint qq{open returned\\n};\n";
		close $fh or die "$script: $!";
		my ($out, $err) = capture {
			system($^X, (map { "-I$_" } grep { !ref } @INC), $script, $missing);
		};
		ok( $out eq '' && $err =~ /\ACan't open '\Q$missing\E'/, "autodie reaches a script with $what in its path" )
			or diag("$out$err");
	}
}

# autodie reaches a package other than main.
ok( !eval q{package Local::Autodie; BEGIN { Cn::Util->import } open my $fh, '<', __FILE__ . '.missing'; 1},
	'autodie is in effect in a package other than main' );

# The first p() of a program loads DDP, which emptied $@ up to 0.0243, so a
# script's first `p $@` printed "".  It needs a fresh perl.
{
	my $script = File::Spec->catfile(tempdir(CLEANUP => 1), 'p.pl');
	open my $fh, '>', $script or die "$script: $!";
	print $fh <<'END';
use Cn::Util;
eval { die "first error\n" };
p $@;
print "kept\n" if $@ =~ /\Afirst error/;
END
	close $fh or die "$script: $!";
	my ($out) = capture {
		system($^X, (map { "-I$_" } grep { !ref } @INC), $script);
	};
	like( $out, qr/first error/, 'the first p $@ prints the error' );
	like( $out, qr/^kept$/m, '...and leaves it in $@' );
}

done_testing;
