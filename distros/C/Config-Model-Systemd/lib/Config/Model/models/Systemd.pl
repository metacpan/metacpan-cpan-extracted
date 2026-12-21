#
# This file is part of Config-Model-Systemd
#
# This software is Copyright (c) 2008-2026 by Dominique Dumont.
#
# This is free software, licensed under:
#
#   The GNU Lesser General Public License, Version 2.1, February 1999
#
use strict;
use warnings;
use v5.20;
use utf8;

return [
  {
    'element' => [
      {
        'cargo' => {
          'config_class_name' => 'Systemd::Service',
          'type' => 'node'
        },
        'index_type' => 'string',
        'name' => 'service',
        'type' => 'hash'
      },
      {
        'cargo' => {
          'config_class_name' => 'Systemd::Socket',
          'type' => 'node'
        },
        'index_type' => 'string',
        'name' => 'socket',
        'type' => 'hash'
      },
      {
        'cargo' => {
          'config_class_name' => 'Systemd::Timer',
          'type' => 'node'
        },
        'index_type' => 'string',
        'name' => 'timer',
        'type' => 'hash'
      }
    ],
    'generated_by' => 'parse-man.pl from systemd doc',
    'name' => 'Systemd',
    'rw_config' => {
      'auto_create' => '1',
      'auto_delete' => '1',
      'backend' => 'Systemd'
    }
  }
]
;
