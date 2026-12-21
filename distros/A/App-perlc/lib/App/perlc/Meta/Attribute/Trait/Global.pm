package App::perlc::Meta::Attribute::Trait::Global;

use strict;
use warnings;

use Moose::Role;

use namespace::autoclean;

# CLI option every command takes, the compile check and perlc config alike,
# such as --lib: traits => ['Global'].  Given with the options to save, but CLI
# merge_cli and remove_cli never save it.
Moose::Util::meta_attribute_alias('Global');

1;

__END__
