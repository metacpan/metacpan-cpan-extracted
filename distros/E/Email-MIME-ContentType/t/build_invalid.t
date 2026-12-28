use v5.12.0;
use warnings;
use Test::More;

use Email::MIME::ContentType;

sub build_croaks {
  my ($builder, $input, $error_re, $desc) = @_;
  my $ok = eval { $builder->($input); 1 };
  ok(!$ok, $desc) && like($@, $error_re, "$desc: error");
}

# CVE-2026-120614
build_croaks(
  \&build_content_type,
  { type => "text\n", subtype => 'plain' },
  qr/Invalid Content-Type 'type'/,
  "a type with a trailing newline",
);

done_testing;
