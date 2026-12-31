use strict;
use warnings;

use Test::More;
use File::Spec;

use FindBin qw ($Bin);
use lib "$Bin/lib";

use Demo;

no warnings 'qw'; # Commas are separators for lists and hashes

sub opts
{
  my ($opts) = 'Demo'->run ('hello', @_);
  return $opts;
}

sub dies
{
  my ($re, $name, @argv) = @_;
  my $called = eval { 'Demo'->run (@argv); 1 };
  ok (! $called, "$name: dies");
  like ($@, $re, "$name: message");
}

my %default =
(
  verbose => undef, level => undef, name => 'bob', count => 1, ratio => 0.5, maybe => undef,
  list => [qw (a b)], ints => [], hash => {k => 'v'},
  clist => [qw (a b)], cints => [], chash => {k => 'v'}, 'with-dash' => undef, help => undef,
);

is_deeply (&opts (), \%default, 'defaults');

is_deeply (&opts (qw (--verbose --name x --count 3 --ratio 1e-3 --with-dash y)),
           {%default, verbose => 1, name => 'x', count => 3, ratio => '1e-3', 'with-dash' => 'y'}, 'scalars');

is_deeply (&opts (qw (-v -c 4)), {%default, verbose => 1, count => 4}, 'aliases');
is (&opts ('--noverbose')->{verbose}, 0, 'negated flag');
is (&opts (qw (--level --level))->{level}, 2, 'counter');
is (&opts ('--maybe')->{maybe}, '', 'optional value');

is_deeply (&opts (qw (--list 1 --list 2,3))->{list}, ['1', '2,3'], 'list replaces default');
is_deeply (&opts (qw (--ints 1 --ints -2))->{ints}, [1, -2], 'list of integers');
is_deeply (&opts (qw (--hash a=b=c,d --hash f=g))->{hash}, {a => 'b=c,d', f => 'g'}, 'hash replaces default');

is_deeply (&opts (qw (--clist 1,2,3))->{clist}, [1, 2, 3], 'compact list');
is_deeply (&opts (qw (--clist 1,2 --clist 3))->{clist}, [3], 'last compact list overrides');
is_deeply (&opts ('--clist', '')->{clist}, [], 'empty compact list');
is_deeply (&opts (qw (--cints 1,-2))->{cints}, [1, -2], 'compact list of integers');
is_deeply (&opts (qw (--chash a=b=c,d,e=f))->{chash}, {a => 'b=c', d => 1, e => 'f'}, 'compact hash');
is_deeply (&opts (qw (--chash a=1,b=2 --chash b=3))->{chash}, {b => 3}, 'last compact hash overrides');

is_deeply (&opts (), \%default, 'defaults are not modified by previous calls');

is_deeply (['Demo'->run (qw (hello f1 --name x f2 -- --name -Dx))],
           [{%default, name => 'x'}, qw (f1 f2 --name -Dx)], 'arguments and --');

is (scalar ('Demo'->run ('hello')), 3, 'result in scalar context');

&dies (qr/^Unknown option: bogus\n/, 'unknown option', qw (hello --bogus));
&dies (qr/^Unknown option: Ifoo\n/i, '-I is not special', qw (hello -Ifoo));
&dies (qr/invalid for option count/, 'invalid integer', qw (hello --count abc));
&dies (qr/invalid for option ints/, 'invalid integer in list', qw (hello --ints x));
&dies (qr/invalid for option cints/, 'invalid integer in compact list', qw (hello --cints 1,x));
&dies (qr/^Command `nosuch' was not found/, 'unknown command', 'nosuch');
&dies (qr/^No command was given\n.*\* hello/s, 'no command');

{
  my $r = 'Demo'->run ('indented', '--name', 'x');
  is ($r->[0], 'x', 'indented routine, POD, shift');
}

{
  my $r = 'Demo'->run (qw (object --path /db --limit 5 a));
  is_deeply ($r, ['Demo', {path => '/db'}, 5, {limit => 5, help => undef}, 'a'], 'object');
  is_deeply (\@Demo::closed, ['/db'], 'destructor');
}

is ('Demo'->run ('class'), 'Demo', 'class');

is_deeply (['Getopt::Click'->getMethodList ('Demo')], [qw (class hello indented object)], 'getMethodList');
is_deeply (['Getopt::Click'->getPackageList ()], ['Demo'], 'getPackageList');

is_deeply ('Getopt::Click'->getOptionList (package => 'Demo', method => 'object'),
           {'path=s' => '/tmp', 'limit=i' => 10, 'help!' => undef}, 'getOptionList');
ok (exists ('Getopt::Click'->getOptionList (package => 'Demo')->{'verbose|v!'}), 'getOptionList for all commands');

{
  my %opts = (verbose => 0, level => 2, name => 'x y', count => 0, ratio => 2, maybe => '',
              list => [1, '2,3'], ints => [], hash => {a => 'b=c,d', d => 'e'},
              clist => [], cints => [1, 2], chash => {a => 'b=c', d => 'e'}, 'with-dash' => '-x', help => undef);
  my @argv = 'Getopt::Click'->hashToCommandLine (package => 'Demo', method => 'hello', opts => {%opts, other => 1});
  my %back = 'Getopt::Click'->commandLineToHash (package => 'Demo', method => 'hello', argv => \@argv);
  is_deeply (\%back, \%opts, 'round trip');
  is_deeply (\@argv, [], 'options were removed');
}

is_deeply (['Getopt::Click'->hashToCommandLine (package => 'Demo', method => 'hello', opts => {list => [1, 2], clist => [1, 2]})],
           [qw (--clist 1,2 --list 1 --list 2)], 'hashToCommandLine for both kinds of lists');

{
  my $hopts = 'Getopt::Click'->getOptionList (package => 'Demo', method => 'hello');
  ok (exists ($hopts->{$_}), "getOptionList: $_") for (qw (list=s@ hash=s% ints=i@ clist=s chash=s cints=s));
}

# Help : exits, hence run as subprocesses

{
  my @inc = map { "-I$_" } ("$Bin/lib", map { 'File::Spec'->rel2abs ($_) } grep { ! ref ($_) } @INC);

  my $run = sub
  {
    open (my $fh, '-|', $^X, @inc, '-MDemo', '-e', "'Demo'->run (\@ARGV)", '--', @_) or die ("Cannot run $^X: $!");
    my $out = do { local $/ = undef; <$fh> };
    close ($fh);
    return ($out, $?);
  };

  my ($all, $rc1) = $run->('--help');
  is ($rc1, 0, 'help: exit code');
  like ($all, qr/\* hello\n.*\* object\n/s, 'help for all commands');

  my ($one, $rc2) = $run->('object', '--help');
  is ($rc2, 0, 'help for a command: exit code');
  like ($one, qr/\* object\n.*--limit .* 10 .* Limit/s, 'help for a command');
  unlike ($one, qr/\* hello/, 'help for a command does not show other commands');
}

for my $spec ('a=x -- Unknown type', '=s', 'a b=s', 'a=s,')
  {
    ok (! eval { &Getopt::Click::parseOption ($spec); 1 }, "invalid specification `$spec'");
  }

&done_testing ();
