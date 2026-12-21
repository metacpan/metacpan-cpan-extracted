package App::perlc::Plugin::Verbose;

use strict;
use warnings;

use parent 'App::perlc::Plugin';

# Display the title
sub on_runtime_preprocess_use {
    my ( $self, $file_being_checked ) = @_;

    print "    @{[ $file_being_checked->pkg ]}\n";

    return;
}

1;

__END__
