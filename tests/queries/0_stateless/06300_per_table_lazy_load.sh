#!/usr/bin/env bash
# Tags: no-replicated-database, no-shared-merge-tree
# This test requires Atomic databases and a non-replicated MergeTree with a local inline disk.

CUR_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../shell_config.sh
. "$CUR_DIR"/../shell_config.sh

EAGER_DB=$CLICKHOUSE_DATABASE_1
LAZY_DB=$CLICKHOUSE_DATABASE_2
DISK_PATH="${CLICKHOUSE_DISKS_FILES}/${CLICKHOUSE_TEST_UNIQUE_NAME}_lazy/"

COLD_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
HOT_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
INHERITED_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
BAD_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')

$CLICKHOUSE_CLIENT --multiline -q "
DROP DATABASE IF EXISTS $EAGER_DB SYNC;
DROP DATABASE IF EXISTS $LAZY_DB SYNC;
CREATE DATABASE $EAGER_DB ENGINE = Atomic;
CREATE DATABASE $LAZY_DB ENGINE = Atomic SETTINGS lazy_load_tables = 1;

ATTACH TABLE $EAGER_DB.invalid UUID '$BAD_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n
    SETTINGS lazy_load = 1, disk = disk(type = local, path = '${CLICKHOUSE_USER_FILES}/${CLICKHOUSE_TEST_UNIQUE_NAME}_invalid/'); -- { serverError BAD_ARGUMENTS }
ATTACH TABLE $EAGER_DB.cold UUID '$COLD_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n
    SETTINGS lazy_load = 1, disk = disk(type = local, path = '$DISK_PATH');
ATTACH TABLE $LAZY_DB.hot UUID '$HOT_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 0;
ATTACH TABLE $LAZY_DB.inherited UUID '$INHERITED_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 'auto';

SELECT name, engine, empty(data_paths), metadata_version FROM system.tables
    WHERE database = '$EAGER_DB' AND name = 'cold';
SELECT name, engine FROM system.tables WHERE database = '$LAZY_DB' ORDER BY name;
SELECT count() FROM $EAGER_DB.cold;
SELECT name, engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'cold';
INSERT INTO $EAGER_DB.cold VALUES (42);

CREATE TABLE $EAGER_DB.created (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 1;
SELECT engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'created';
DETACH TABLE $EAGER_DB.created SYNC;
ATTACH TABLE $EAGER_DB.created;
SELECT engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'created';

DETACH DATABASE $EAGER_DB;
ATTACH DATABASE $EAGER_DB;
DETACH DATABASE $LAZY_DB;
ATTACH DATABASE $LAZY_DB;
SELECT name, engine FROM system.tables WHERE database = '$EAGER_DB' ORDER BY name;
SELECT name, engine FROM system.tables WHERE database = '$LAZY_DB' ORDER BY name;
SELECT count() FROM system.parts WHERE database = '$EAGER_DB' AND table = 'cold' AND active;
SELECT n FROM $EAGER_DB.cold;
SELECT count() FROM system.parts WHERE database = '$EAGER_DB' AND table = 'cold' AND active;

DROP TABLE $EAGER_DB.created SYNC;
DROP DATABASE $EAGER_DB SYNC;
DROP DATABASE $LAZY_DB SYNC;
"
