# NAME

Module::Build::Pluggable::ReadmeMarkdownFromPod - Make README.mkdn from POD.

# SYNOPSIS

    use Module::Build::Pluggable (
        'ReadmeMarkdownFromPod',
    );

# DESCRIPTION

This plugin generates README.mkdn from pod file.

# OPTIONS

- filename

        use Module::Build::Pluggable (
            'ReadmeMarkdownFromPod' => {
                filename => 'lib/Foo.pod'
            },
        );

    You can specify the source pod filename. If you don't specify the filename, this plugin uses dist\_version\_from file.

- clean (Default: 0)

    If you set this flag as true value, this plugin adds README.mkdn to cleanup file list.

# AUTHOR

Tokuhiro Matsuno &lt;tokuhirom AAJKLFJEF@ GMAIL COM>

And this module is based on [Module::Install::ReadmeMarkdownFromPod](https://metacpan.org/pod/Module%3A%3AInstall%3A%3AReadmeMarkdownFromPod)

# SEE ALSO

[Module::Build::Pluggable](https://metacpan.org/pod/Module%3A%3ABuild%3A%3APluggable), [Module::Build](https://metacpan.org/pod/Module%3A%3ABuild), [Module::Install::ReadmeMarkdownFromPod](https://metacpan.org/pod/Module%3A%3AInstall%3A%3AReadmeMarkdownFromPod)

# LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
