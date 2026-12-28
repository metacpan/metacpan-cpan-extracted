use strict;
use warnings;
use Test::More;

# PARANOID has to be set before MIME::Lite is loaded, because that's when it
# decides whether to use the optional modules.
BEGIN { $MIME::Lite::PARANOID = 1 }
use MIME::Lite;

# MIME::Lite lists the optional modules it uses in X-Mailer, as "(F2.86;
# T2.30; A2.22; ...)", by a letter for each.  We check that list, rather than
# %INC, because something else, like the test harness, may load the modules.
sub module_is_unused {
  my ($letter, $module) = @_;

  my $mailer = MIME::Lite->new(Data => 'hi')->get('X-Mailer');
  my ($uses) = $mailer =~ /\((.*)\)/;
  my @letters = map {; substr $_, 0, 1 } split /; /, ($uses // '');

  ok(!(grep { $_ eq $letter } @letters), "$module is not used")
    or diag "X-Mailer: $mailer";
}

module_is_unused(A => 'Mail::Address');
module_is_unused(T => 'MIME::Types');
module_is_unused(B => 'MIME::Base64');
module_is_unused(Q => 'MIME::QuotedPrint');

is(
  \&MIME::Lite::extract_only_addrs,
  \&MIME::Lite::my_extract_only_addrs,
  "extract_only_addrs is the built-in parser",
);

done_testing;
