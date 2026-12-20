package JSON::API::v1;
our $VERSION = '0.004';
# ABSTRACT: A JSON API object according to jsonapi.org v1 specification

use v5.26;
use Object::Pad;

class JSON::API::v1 :does(JSON::API::v1::Roles::TO_JSON)
    :does(JSON::API::v1::Roles::MetaObject)
    :does(JSON::API::v1::Roles::Links);

use Carp qw(croak);
use List::Util qw(uniq);

field $is_set    :param       = 0;
field $jsonapi   :param       = undef;

field @resources;
field @errors;
field @included;

sub BUILDARGS {
    my ($self, %args) = @_;

    foreach (qw(data included errors)) {
        next unless exists $args{$_};

        if (!defined $args{$_}) {
            delete $args{$_};
        }
        elsif (ref $args{$_} ne "ARRAY") {
            $args{$_} = [$args{$_}];
        }
    }
    if (exists $args{data} && @{ $args{data} } > 1) {
        if (exists $args{is_set} && !$args{is_set}) {
            croak(
                "You are entering a set of data and telling me you are not a"
                    . " set, this is incorrect!");
        }
        $args{is_set} = 1 unless exists $args{is_set};
    }
    return %args;
}

ADJUSTPARAMS {
    my $args = shift;

    $self->add_data(@{ $args->{data} })    if $args->{data};
    $self->add_error(@{ $args->{errors} }) if $args->{errors};
    $self->add_included(@{ $args->{included} }) if $args->{included};
}

method TO_JSON {
    return $self->as_error_object if $self->has_errors;
    return $self->as_data_object();
}

method has_errors {
    return 1 if @errors;
    return 0;
}

method add_error {
    push(@errors, @_);
}

method as_error_object {
    my %rv;
    $rv{errors} = \@errors;
    $self->_document_members(\%rv);
    return \%rv;
}

method _document_members ($rv) {
    $rv->{meta}    = $self->meta_object if $self->has_meta_object;
    $rv->{links}   = $self->links       if $self->has_links;
    $rv->{jsonapi} = $jsonapi           if $self->has_jsonapi;
    return;
}

method as_data_object {
    my %rv;

    if ($is_set) {
        @resources = uniq @resources;
        $rv{data} = \@resources;
    }
    elsif ($self->has_data || !$self->has_meta_object) {
        $rv{data} = $resources[0];
    }

    $rv{included} = \@included if exists $rv{data} && $self->has_included;
    $self->_document_members(\%rv);
    return \%rv;
}

method add_data {
    push(@resources, @_);
}

method has_data {
    return 1 if @resources;
    return 0;
}

method add_included {
    push(@included, @_);
    return;
}

method has_included {
    return 1 if @included;
    return 0;
}

method has_jsonapi {
    return 1 if $jsonapi;
    return 0;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1 - A JSON API object according to jsonapi.org v1 specification

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use JSON::API::v1;

    my $object = JSON::API::v1->new(
        data => JSON::API::v1::Resource->new(
            ...
        );
    );

    $object->add_error(JSON::API::v1::Error->new(...));

    $object->add_relationship(JSON::API::v1::Error->new(...));

=head1 DESCRIPTION

This module implements a JSON API object as defined by L<https://jsonapi.org>.
This object adheres to the v1 specification

=head1 ATTRIBUTES

=head2 data

This data object is there a L<JSON::API::v1::Resource> lives.

=head2 errors

This becomes an array ref of L<JSON::API::v1::Error> once you start
adding errors to this object object via C<add_error>.

=head2 included

This becomes an array ref of L<JSON::API::v1::Resource> once you start
adding additional resources to this object object via C<add_included>.

=head2 is_set

This is to tell the object it is a set and you can add data to it via
C<add_data>. It will in turn JSON-y-fi the data to an array of the data you've
added. If you don't set this via the constructer, please read the documentation
of L<JSON::API::v1/add_data>

=head1 METHODS

=head2 add_data

You can add individual L<JSON::API::v1::Resource> objects to the
toplevel object. If you have not set is_set the first call to this function
will assume you're adding data and thus want to be a set.

=head2 add_error

You can add individual L<JSON::API::v1::Error> objects to the
toplevel object.

=head2 add_included

You can add individual L<JSON::API::v1::Resource> objects to the
toplevel object.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
