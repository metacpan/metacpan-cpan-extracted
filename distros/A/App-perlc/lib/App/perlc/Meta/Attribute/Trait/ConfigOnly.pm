package App::perlc::Meta::Attribute::Trait::ConfigOnly;

use strict;
use warnings;

use Moose::Role;

use namespace::autoclean;

# CLI option only perlc config takes, such as a custom option's --description:
# traits => ['ConfigOnly'].  Given with the options to save, but CLI merge_cli
# and remove_cli never save it.  Not for the compile check, nor its --help.
Moose::Util::meta_attribute_alias('ConfigOnly');

1;

__END__
