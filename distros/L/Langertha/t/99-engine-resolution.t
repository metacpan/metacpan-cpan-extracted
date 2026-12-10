#!/usr/bin/env perl
use strict;
use warnings;
use Test2::Bundle::More;
use Scalar::Util qw( blessed );
use lib 't/lib';

use Langertha;

{
  my $classes = Langertha->available_engine_classes;
  ok(ref($classes) eq 'ARRAY', 'available_engine_classes returns arrayref');
  ok((grep { $_ eq 'Langertha::Engine::OpenAI' } @$classes), 'discovered core engine class');
  ok((grep { $_ eq 'LangerthaX::Engine::TestEngine' } @$classes), 'discovered LangerthaX test engine class');
}

{
  my $ids = Langertha->available_engine_ids;
  ok(ref($ids) eq 'ARRAY', 'available_engine_ids returns arrayref');
  ok((grep { $_ eq 'openai' } @$ids), 'includes core engine id');
  ok((grep { $_ eq 'testengine' } @$ids), 'includes LangerthaX engine id');
}

is(
  Langertha->resolve_engine_class('OpenAI'),
  'Langertha::Engine::OpenAI',
  'resolves core engine short name',
);

is(
  Langertha->resolve_engine_class('Langertha::Engine::OpenAI'),
  'Langertha::Engine::OpenAI',
  'resolves fully-qualified core engine class',
);

is(
  Langertha->resolve_engine_class('TestEngine'),
  'LangerthaX::Engine::TestEngine',
  'falls back to LangerthaX custom engine',
);

eval { Langertha->resolve_engine_class('NoSuchEngine') };
like($@, qr/Engine 'NoSuchEngine' not found/, 'unknown engine croaks');

# "Not found" means only that the candidate's own file is missing from @INC.
# Any other load failure -- a name that is no module name, a dependency the
# engine itself loads and that is missing -- is croaked as it is, at the caller,
# so a broken engine is not reported as an absent one. The file name to look
# for comes from Module::Runtime (karr k434).
{
  eval { Langertha->resolve_engine_class('Bad-Name') };
  like($@, qr/Bad-Name/, 'a name that is no module name croaks naming it');
  unlike($@, qr/not found \(tried:/, '... and is not reported as not found');
  like($@, qr/ at \Q${\__FILE__}\E line \d+/, '... at the caller');
}

{
  local @INC = ( sub {
    my ( undef, $file ) = @_;
    return unless $file eq 'LangerthaX/Engine/NeedsMissingDep.pm';
    my $source = "package LangerthaX::Engine::NeedsMissingDep;\n"
      . "use Langertha::No::Such::Dependency;\n1;\n";
    open my $fh, '<', \$source or die "cannot open in-memory source: $!";
    return $fh;
  }, @INC );
  eval { Langertha->resolve_engine_class('LangerthaX::Engine::NeedsMissingDep') };
  like($@, qr/\ACan't locate Langertha\/No\/Such\/Dependency\.pm in \@INC/,
    'an engine whose own dependency is missing croaks the missing dependency');
  unlike($@, qr/not found \(tried:/, '... and is not reported as not found');
}

{
  my $engine = Langertha->new_engine('TestEngine', answer => 42);
  ok(blessed($engine) && $engine->isa('LangerthaX::Engine::TestEngine'), 'new_engine builds custom engine instance');
  is($engine->{answer}, 42, 'new_engine passes constructor params');
}

{
  eval { Langertha->new_engine('OpenAIBase', api_key => 'k') };
  like($@, qr/url/, 'new_engine surfaces constructor errors from resolved class');
}

{
  eval { Langertha->new_engine('OpenAI', 'api_key') };
  like($@, qr/key\/value pairs/, 'new_engine validates constructor arg pairing');
}

done_testing;
