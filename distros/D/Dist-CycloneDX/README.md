# NAME

Dist::CycloneDX - Generate CycloneDX components from module metadata

# SYNOPSIS

```perl
my $bom = ... # SBOM::CycloneDX object

my $cdx = Dist::CycloneDX->new(
    name    => 'Moo',
    version => '2.000000',
);

$bom->components->add( $cdx->component );
```

# DESCRIPTION

This module generates a [SBOM::CycloneDX::Component](https://metacpan.org/pod/SBOM%3A%3ACycloneDX%3A%3AComponent) for a Perl distribution, based on metadata downloaded from [MetaCPAN](https://metacpan.org).

# RECENT CHANGES

Changes for version v0.4.3 (2026-12-24)

- Bug Fixes
    - Normalised Perl versions and updated old git repositories/issue trackers.
    - Fixed handling of some core/dual-life modules on older Perls.
    - Added explicit requirement for LWP::Protocol::https.

See the `Changes` file for more details.

# REQUIREMENTS

This module lists the following modules as runtime dependencies:

- [Carp](https://metacpan.org/pod/Carp)
- [Cpanel::JSON::XS](https://metacpan.org/pod/Cpanel%3A%3AJSON%3A%3AXS) version 4.09 or later
- [Email::Address::XS](https://metacpan.org/pod/Email%3A%3AAddress%3A%3AXS)
- [LWP::Protocol::https](https://metacpan.org/pod/LWP%3A%3AProtocol%3A%3Ahttps)
- [LWP::UserAgent](https://metacpan.org/pod/LWP%3A%3AUserAgent)
- [List::Util](https://metacpan.org/pod/List%3A%3AUtil)
- [Module::CoreList](https://metacpan.org/pod/Module%3A%3ACoreList)
- [Module::Load](https://metacpan.org/pod/Module%3A%3ALoad)
- [Module::Manifest](https://metacpan.org/pod/Module%3A%3AManifest)
- [Moo](https://metacpan.org/pod/Moo) version 1 or later
- [PerlX::Maybe](https://metacpan.org/pod/PerlX%3A%3AMaybe)
- [SBOM::CycloneDX](https://metacpan.org/pod/SBOM%3A%3ACycloneDX) version 1.09 or later
- [Scalar::Util](https://metacpan.org/pod/Scalar%3A%3AUtil)
- [Types::Common](https://metacpan.org/pod/Types%3A%3ACommon)
- [URI](https://metacpan.org/pod/URI)
- [URI::PackageURL](https://metacpan.org/pod/URI%3A%3APackageURL)
- [URI::Template](https://metacpan.org/pod/URI%3A%3ATemplate)
- [experimental](https://metacpan.org/pod/experimental)
- [namespace::clean](https://metacpan.org/pod/namespace%3A%3Aclean)
- [perl](https://metacpan.org/pod/perl) version v5.24.0 or later
- [version](https://metacpan.org/pod/version) version 0.77 or later

See the `cpanfile` file for the full list of prerequisites.

# INSTALLATION

The latest version of this module (along with any dependencies) can be installed from [CPAN](https://www.cpan.org) with the `cpan` tool that is included with Perl:

```
cpan Dist::CycloneDX
```

You can also extract the distribution archive and install this module (along with any dependencies):

```
cpan .
```

You can also install this module manually using the following commands:

```
perl Makefile.PL
make
make test
make install
```

If you are working with the source repository, then it may not have a `Makefile.PL` file.  But you can use the [Dist::Zilla](https://dzil.org/) tool in anger to build and install this module:

```
dzil build
dzil test
dzil install --install-command="cpan ."
```

For more information, see [How to install CPAN modules](https://www.cpan.org/modules/INSTALL.html).

# SUPPORT

Only the latest version of this module will be supported.

This module requires Perl v5.24 or later.
Future releases may only support Perl versions released in the last ten (10) years.

## Reporting Bugs and Submitting Feature Requests

Please report any bugs or feature requests on the bugtracker website
[https://github.com/robrwo/perl-Dist-CycloneDX/issues](https://github.com/robrwo/perl-Dist-CycloneDX/issues)

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

If the bug you are reporting has security implications which make it inappropriate to send to a public issue tracker,
then see `SECURITY.md` for instructions how to report security vulnerabilities.

# SOURCE

The development version is on github at [https://github.com/robrwo/perl-Dist-CycloneDX](https://github.com/robrwo/perl-Dist-CycloneDX)
and may be cloned from [https://github.com/robrwo/perl-Dist-CycloneDX.git](https://github.com/robrwo/perl-Dist-CycloneDX.git)

# AUTHOR

Robert Rothenberg <perl@rhizomnic.com>

# CONTRIBUTOR

Leon Timmermans <fawaka@gmail.com>

# COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Robert Rothenberg.

This is free software, licensed under:

```
The Artistic License 2.0 (GPL Compatible)
```

# SEE ALSO

[SBOM::CycloneDX](https://metacpan.org/pod/SBOM%3A%3ACycloneDX)
