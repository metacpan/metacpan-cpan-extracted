package App::perlc::Meta::Attribute::Trait::ImplementedByPlugin;

use strict;
use warnings;

use Moose::Role;

use namespace::autoclean;

# CLI option implemented by a plugin: traits => ['ImplementedByPlugin'], module
# named by plugin_module.  True value adds the plugin; each element of an ArrayRef
# adds it with that config.  Or plugin_setting names the plugin's setting the
# value is set on, changing how the plugin behaves without adding config.
Moose::Util::meta_attribute_alias('ImplementedByPlugin');

has 'plugin_module' => (
    is       => 'ro',
    isa      => 'Str',
    required => 1,
);

has 'plugin_setting' => (
    is        => 'ro',
    isa       => 'Str',
    predicate => 'is_plugin_setting',
);

1;

__END__
