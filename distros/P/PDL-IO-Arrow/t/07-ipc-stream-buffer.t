use strict;
use warnings;
use PDL::LiteF;
use PDL::Bad;
use Test::More;
use PDL::IO::Arrow qw(rarrow_ipc_stream warrow_ipc_stream);

my $x = float([ 1.5, 2.5, 3.5 ]);
my $y = long([ 10, 20, 30 ]);
$y->badflag(1);
$y->setbadat(1);
my $s = [ 'alpha', undef, 'gamma' ];

my $bytes = warrow_ipc_stream({ x => $x, y => $y, s => $s });
ok(defined($bytes) && length($bytes) > 0, 'warrow_ipc_stream returned non-empty IPC stream bytes');

my $out = rarrow_ipc_stream($bytes);
is_deeply([ $out->{x}->list ], [ 1.5, 2.5, 3.5 ], 'float column round-tripped via IPC stream');
ok($out->{y}->badflag, 'nullable int column preserved badflag');
ok($out->{y}->isbad->at(1), 'null element preserved as BAD');
is($out->{y}->at(0), 10, 'good element 0 preserved');
is($out->{y}->at(2), 30, 'good element 2 preserved');
is_deeply($out->{s}, [ 'alpha', undef, 'gamma' ], 'UTF-8 string arrayref round-tripped');

my $idx_ok = eval { warrow_ipc_stream({ idx => indx([ 1, 2, 3 ]) }); 1 };
ok(!$idx_ok, 'PDL_IND rejected on warrow_ipc_stream');

done_testing;
