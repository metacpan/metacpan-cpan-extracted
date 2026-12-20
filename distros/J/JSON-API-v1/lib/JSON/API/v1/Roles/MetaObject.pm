package JSON::API::v1::Roles::MetaObject;
our $VERSION = '0.004';
use v5.26;
use Object::Pad;

# ABSTRACT: Foo needs an abstract

role JSON::API::v1::Roles::MetaObject;

field $meta_object :reader :param(meta) = undef;

method has_meta_object {
    return 1 if $meta_object;
    return 0;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Roles::MetaObject - Foo needs an abstract

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use Foo;

=head1 DESCRIPTION

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
