package inc::DualLicense;
# Traegt die GPL 3 als zweite Lizenz in META.json und META.yml ein.
# Die Artistic License kommt aus "license = Artistic_1_0" in der dist.ini.
use Moose;
with 'Dist::Zilla::Role::MetaProvider';

sub metadata { return { license => ['gpl_3'] } }

__PACKAGE__->meta->make_immutable;
1;
