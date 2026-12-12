"""Check named table operations against the CLI's pandas results in a temporary folder."""
from __future__ import annotations

import base64
import json
import math
from pathlib import Path

from numeric_parity import native_batch


def table_inputs():
    yield "load_data ledger.csv"
    yield "list_datasets"
    yield "data_info ledger"
    yield "select_columns ledger city unit"
    yield "describe_data ledger"
    yield "missing_values ledger"
    yield "unique_values ledger city"
    yield "detect_outliers ledger unit"
    for method in ("pearson", "spearman", "kendall"):
        yield f"correlation_matrix ledger {method}"
    for method in ("sum", "count", "mean", "median", "min", "max", "std"):
        yield f"aggregate_data ledger {method}"
        yield f"groupby ledger city {method}"
    yield "groupby ledger bucket sum"
    yield "crosstab ledger city day"
    yield "crosstab ledger city bucket"
    yield "pivot_table ledger unit city day sum"
    yield "pivot_table ledger cost bucket city mean"
    yield "pivot_table ledger unit city"
    yield "pivot_table ledger unit bucket day sum"
    yield "pivot_table ledger unit city serial mean"
    for op in ("==", "!=", "<", "<=", ">", ">="):
        yield f"filter_data ledger unit {op} 5 above"
    yield "filter_data ledger city == a above"
    yield "select_columns above city cost"
    yield "sort_data ledger serial false ordered"
    yield "drop_nulls ledger complete"
    for method in ("median", "mean", "mode", "-7"):
        yield f"fill_nulls ledger {method} filled"
    yield "rename_column ledger cost price renamed"
    yield "add_column ledger price 0.08 priced"
    yield "normalize_data ledger minmax scaled"
    yield "normalize_data ledger zscore standardized"
    yield "bin_data ledger unit 4 bands"
    yield "bin_data bands unit 2 smaller"
    yield "sample_data ledger 3 selection"
    yield "list_datasets"
    yield "save_data complete swift.csv"


def compare_tables(engine, probe, environment):
    import pandas as pd
    from utils.data_io import get_data_manager

    # Category 10 must sort after 2. An observed city/day pair has only
    # a missing unit, which is distinct from a pair that never occurred.
    Path("ledger.csv").write_text(
        "city,day,unit,cost,bucket,serial\n"
        "b,Wed,5,2.5,1,1\n"
        "a,Mon,7,9,10,2\n"
        "a,Tue,,12,2,3\n"
        "b,Tue,6,-4,2,4\n"
        "b,Wed,7,,1,5\n"
        "a,Mon,102,1,1,6\n"
        "b,Mon,0,2,10,7\n"
        "a,Wed,-3,12,2,8\n",
        encoding="utf-8",
    )
    commands = list(table_inputs())
    answers = native_batch(commands, probe, environment)
    tables = get_data_manager()

    def same_cell(want, got):
        if pd.isna(want):
            return got is None
        if isinstance(want, str):
            return got == want
        return got is not None and math.isclose(float(got), float(want), abs_tol=1e-12, rel_tol=1e-8)

    def check_frame(reference, value):
        headings = list(map(str, reference.columns))
        assert value["columns"] == headings, (value["columns"], headings)
        expected = list(reference.itertuples(index=False, name=None))
        assert len(expected) == len(value["data"]), (len(expected), len(value["data"]))
        for row, actual in zip(expected, value["data"]):
            assert len(row) == len(actual)
            assert all(same_cell(x, y) for x, y in zip(row, actual)), (row, actual)

    def check(command, response):
        name, *args = command.split()
        result = engine.execute(command.replace("swift.csv", "python.csv")).result
        assert "value" in response, response
        kind, body = next(iter(response["value"].items()))
        value = body["_0"]
        if name == "load_data":
            assert result == value
        elif name == "save_data":
            # CSV carries no dtype metadata. A column with a missing value
            # can remain float in pandas even after filtering to whole numbers.
            pd.testing.assert_frame_equal(pd.read_csv("python.csv"), pd.read_csv("swift.csv"),
                                          check_exact=True, check_dtype=False)
        elif name == "list_datasets":
            assert set(result) == set(value.split(", "))
        elif name in ("unique_values", "detect_outliers"):
            assert kind == "report"
            actual = json.loads(base64.b64decode(value))
            assert result.keys() == actual.keys()
            for field, expected in result.items():
                if isinstance(expected, (dict, list)):
                    assert actual[field] == expected
                else:
                    assert same_cell(expected, actual[field])
        elif name == "data_info":
            assert [row[0] for row in value["data"]] == result["column_names"]
            for column, label, rows, missing in value["data"]:
                dtype = result["dtypes"][column]
                assert label == ("Number" if dtype.startswith(("int", "float")) else "Text")
                assert int(rows) == result["rows"]
                assert int(missing) == result["missing_values"][column]
        elif name == "sample_data":
            # The two samplers draw independently and without replacement.
            sample = tables.get_dataset("selection")
            assert len(sample) == len(value["data"]) == 3
            serials = [int(row[-1]) for row in value["data"]]
            assert len(set(serials)) == 3
            source = tables.get_dataset("ledger").set_index("serial", drop=False)
            check_frame(source.loc[serials], value)
        elif name == "aggregate_data":
            check_frame(result.to_frame(name=args[-1]).T.rename_axis("Statistic").reset_index(), value)
        elif name in ("describe_data", "missing_values", "correlation_matrix"):
            label = "Statistic" if name == "describe_data" else "Column"
            frame = result.rename_axis(label).reset_index()
            if name == "missing_values":
                frame.columns = ["Column", "Missing", "%"]
            check_frame(frame, value)
        elif name in ("groupby", "pivot_table", "crosstab"):
            check_frame(result.reset_index(), value)
        elif name == "select_columns":
            check_frame(result, value)
        else:
            # A transformation returns a status on the terminal and a preview
            # on the phone. Compare the saved output with the preview itself.
            frame = tables.get_dataset(args[-1]).copy()
            if name == "bin_data":
                codes = frame["unit_binned"].cat.codes
                frame["unit_binned"] = (codes + 1).where(codes >= 0)
            check_frame(frame, value)

    differences = []
    for command, response in zip(commands, answers):
        try:
            check(command, response)
        except (AssertionError, TypeError, ValueError, KeyError) as error:
            differences.append(f"{command} → {error}")
    if differences:
        raise AssertionError(f"{len(differences)} table differences\n" + "\n".join(differences[:15]))
    names = {command.split()[0] for command in commands}
    print(f"Matched {len(commands)} table checks across {len(names)} commands")
    return commands
