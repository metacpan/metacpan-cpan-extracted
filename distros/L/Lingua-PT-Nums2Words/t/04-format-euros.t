use strict;
use warnings;
use Test::More;
use Lingua::PT::Nums2Words qw(format_euros);

is(format_euros(0), 'zero euros');
is(format_euros('-0,00'), 'zero euros');
is(format_euros(1), 'um euro');
is(format_euros('2.00'), 'dois euros');
is(format_euros('0001.01'), 'um euro e um cêntimo');
is(format_euros('1000.05'), 'mil euros e cinco cêntimos', 'RT #23488');
is(format_euros('1.5'), 'um euro e cinquenta cêntimos');
is(format_euros('1,50'), 'um euro e cinquenta cêntimos');
is(format_euros('.05'), 'cinco cêntimos');
is(format_euros(',01'), 'um cêntimo');
is(format_euros('0.29'), 'vinte e nove cêntimos');
is(format_euros('-2,03'), 'menos dois euros e três cêntimos');
is(format_euros('1000000'), 'um milhão de euros');
is(format_euros('2000000.01'), 'dois milhões de euros e um cêntimo');
is(format_euros('1000002'), 'um milhão e dois euros');
like(format_euros('999999999999999.99'), qr/ euros e noventa e nove cêntimos\z/);

is(format_euros(undef), undef, 'undefined amount');
for my $invalid ('', '-', '.', '1.', '1.234', '1.000,00', '1e2', "2\n", '1000000000000000') {
  is(format_euros($invalid), undef, "reject invalid amount [$invalid]");
}

done_testing();
