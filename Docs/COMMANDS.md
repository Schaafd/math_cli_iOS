# Command catalog

Pick a command in **Library** to see the syntax, pin it or open an example. Review filenames before running import, export or script commands. For the tables below, load the example data in **Library → Memory** first.

Generated from the terminal reference by [refresh_parity.py](../Tools/refresh_parity.py). Read [Compatibility and limits](PARITY.md) for platform differences.

## Algebra

| Command | Example |
| --- | --- |
| `ceil` | `ceil -3.75` |
| `exp` | `exp 2` |
| `floor` | `floor -3.75` |
| `mod` | `mod 17 5` |
| `remainder` | `remainder 17 5` |
| `round` | `round 3.14159 3` |
| `trunc` | `trunc -3.75` |

## Arithmetic

| Command | Example |
| --- | --- |
| `abs` | `abs -12` |
| `add` | `add 38 4` |
| `divide` | `divide 126 3` |
| `ln` | `ln 2` |
| `log` | `log 100 10` |
| `log10` | `log10 1000` |
| `multiply` | `multiply 6 7` |
| `power` | `power 2 10` |
| `sqrt` | `sqrt 144` |
| `subtract` | `subtract 50 8` |

## Calculus

| Command | Example |
| --- | --- |
| `derivative` | `derivative 'x^3 + 2*x' x` |
| `derivative2` | `derivative2 'x^3' x` |
| `divergence` | `divergence [0,1,4] [0,2,4]` |
| `expand` | `expand '(x+2)^3'` |
| `factor` | `factor 'x^2-9'` |
| `gradient` | `gradient 'x*y' x y` |
| `integrate` | `integrate 'x^2' 0 3` |
| `integrate_symbolic` | `integrate_symbolic '2*x' x` |
| `laplacian` | `laplacian 'x^2+y^2' x y` |
| `limit` | `limit 'sin(x)/x' x 0` |
| `partial` | `partial 'x^2*y' x` |
| `series` | `series 0 10 2` |
| `simplify` | `simplify '(x^2-1)/(x-1)'` |
| `solve_ode` | `solve_ode 2 1 0 4 4` |
| `taylor` | `taylor 'sin(x)' x 0 5` |

## Complex

| Command | Example |
| --- | --- |
| `cadd` | `cadd 3 4 1 2` |
| `ccos` | `ccos 3 4` |
| `cdiv` | `cdiv 3 4 1 2` |
| `cexp` | `cexp 3 4` |
| `cis` | `cis 1.5707963` |
| `clog` | `clog 3 4` |
| `cmul` | `cmul 3 4 1 2` |
| `complex` | `complex 3 4` |
| `complex_add` | `complex_add 3 4 1 2` |
| `complex_conjugate` | `complex_conjugate 3 4` |
| `complex_divide` | `complex_divide 3 4 1 2` |
| `complex_exp` | `complex_exp 3 4` |
| `complex_log` | `complex_log 3 4` |
| `complex_magnitude` | `complex_magnitude 3 4` |
| `complex_multiply` | `complex_multiply 3 4 1 2` |
| `complex_phase` | `complex_phase 3 4` |
| `complex_power` | `complex_power 1 1 2` |
| `complex_subtract` | `complex_subtract 3 4 1 2` |
| `conjugate` | `conjugate 3 4` |
| `cpow` | `cpow 3 4 1 2` |
| `cpower` | `cpower 3 4 1 2` |
| `csin` | `csin 3 4` |
| `csqrt` | `csqrt 3 4` |
| `csub` | `csub 3 4 1 2` |
| `ctan` | `ctan 3 4` |
| `from_polar` | `from_polar 2 1.5707963` |
| `imag_part` | `imag_part 3 4` |
| `magnitude` | `magnitude 3 4` |
| `phase` | `phase 3 4` |
| `polar` | `polar 3 4` |
| `polar_to_rect` | `polar_to_rect 2 1.5707963` |
| `real_part` | `real_part 3 4` |
| `rect_to_polar` | `rect_to_polar 3 4` |
| `rectangular` | `rectangular 3 4` |

## Constants

| Command | Example |
| --- | --- |
| `avogadro` | `avogadro` |
| `boltzmann` | `boltzmann` |
| `e` | `e` |
| `electron_mass` | `electron_mass` |
| `elementary_charge` | `elementary_charge` |
| `euler_gamma` | `euler_gamma` |
| `golden_ratio` | `golden_ratio` |
| `gravitational_constant` | `gravitational_constant` |
| `ln10` | `ln10` |
| `ln2` | `ln2` |
| `neutron_mass` | `neutron_mass` |
| `pi` | `pi` |
| `planck` | `planck` |
| `proton_mass` | `proton_mass` |
| `speed_of_light` | `speed_of_light` |
| `sqrt2` | `sqrt2` |
| `sqrt3` | `sqrt3` |
| `tau` | `tau` |

## Control flow

| Command | Example |
| --- | --- |
| `and` | `and true false` |
| `eq` | `eq 12 8` |
| `gt` | `gt 12 8` |
| `gte` | `gte 12 8` |
| `if` | `if true 42 0` |
| `is_bool` | `is_bool true` |
| `is_number` | `is_number 42` |
| `is_string` | `is_string hello` |
| `lt` | `lt 12 8` |
| `lte` | `lte 12 8` |
| `neq` | `neq 12 8` |
| `not` | `not false` |
| `or` | `or true false` |

## Conversion

| Command | Example |
| --- | --- |
| `acres_to_square_meters` | `acres_to_square_meters 10` |
| `bar_to_pascal` | `bar_to_pascal 10` |
| `bytes_to_gb` | `bytes_to_gb 1024` |
| `bytes_to_kb` | `bytes_to_kb 1024` |
| `bytes_to_mb` | `bytes_to_mb 1024` |
| `bytes_to_tb` | `bytes_to_tb 1024` |
| `calories_to_joules` | `calories_to_joules 10` |
| `celsius_to_fahrenheit` | `celsius_to_fahrenheit 20` |
| `celsius_to_kelvin` | `celsius_to_kelvin 10` |
| `centimeters_to_inches` | `centimeters_to_inches 10` |
| `days_to_hours` | `days_to_hours 10` |
| `fahrenheit_to_celsius` | `fahrenheit_to_celsius 68` |
| `fahrenheit_to_kelvin` | `fahrenheit_to_kelvin 10` |
| `feet_to_meters` | `feet_to_meters 10` |
| `fluid_ounces_to_milliliters` | `fluid_ounces_to_milliliters 10` |
| `gallons_to_liters` | `gallons_to_liters 10` |
| `gb_to_bytes` | `gb_to_bytes 10` |
| `grams_to_ounces` | `grams_to_ounces 10` |
| `grams_to_pounds` | `grams_to_pounds 10` |
| `hours_to_seconds` | `hours_to_seconds 10` |
| `inches_to_centimeters` | `inches_to_centimeters 10` |
| `inches_to_meters` | `inches_to_meters 10` |
| `joules_to_calories` | `joules_to_calories 10` |
| `joules_to_kwh` | `joules_to_kwh 10` |
| `kb_to_bytes` | `kb_to_bytes 10` |
| `kelvin_to_celsius` | `kelvin_to_celsius 10` |
| `kelvin_to_fahrenheit` | `kelvin_to_fahrenheit 10` |
| `kilograms_to_pounds` | `kilograms_to_pounds 10` |
| `kilometers_to_miles` | `kilometers_to_miles 10` |
| `kph_to_mph` | `kph_to_mph 10` |
| `kwh_to_joules` | `kwh_to_joules 10` |
| `liters_to_gallons` | `liters_to_gallons 10` |
| `liters_to_quarts` | `liters_to_quarts 10` |
| `mb_to_bytes` | `mb_to_bytes 10` |
| `meters_to_feet` | `meters_to_feet 10` |
| `meters_to_inches` | `meters_to_inches 10` |
| `miles_to_kilometers` | `miles_to_kilometers 10` |
| `milliliters_to_fluid_ounces` | `milliliters_to_fluid_ounces 10` |
| `minutes_to_seconds` | `minutes_to_seconds 10` |
| `mph_to_kph` | `mph_to_kph 10` |
| `mph_to_mps` | `mph_to_mps 10` |
| `mps_to_mph` | `mps_to_mph 10` |
| `ounces_to_grams` | `ounces_to_grams 10` |
| `pascal_to_bar` | `pascal_to_bar 10` |
| `pascal_to_psi` | `pascal_to_psi 10` |
| `pounds_to_grams` | `pounds_to_grams 10` |
| `pounds_to_kilograms` | `pounds_to_kilograms 10` |
| `psi_to_pascal` | `psi_to_pascal 10` |
| `quarts_to_liters` | `quarts_to_liters 10` |
| `seconds_to_milliseconds` | `seconds_to_milliseconds 10` |
| `square_feet_to_square_meters` | `square_feet_to_square_meters 10` |
| `square_meters_to_acres` | `square_meters_to_acres 10` |
| `square_meters_to_square_feet` | `square_meters_to_square_feet 10` |
| `tb_to_bytes` | `tb_to_bytes 10` |
| `weeks_to_days` | `weeks_to_days 10` |
| `years_to_days` | `years_to_days 10` |

## Data analysis

| Command | Example |
| --- | --- |
| `correlation_matrix` | `correlation_matrix measures` |
| `crosstab` | `crosstab measures city day` |
| `data_info` | `data_info measures` |
| `describe_data` | `describe_data measures` |
| `detect_outliers` | `detect_outliers measures cost` |
| `groupby` | `groupby measures city sum` |
| `list_datasets` | `list_datasets` |
| `load_data` | `load_data measures.csv` |
| `missing_values` | `missing_values measures` |
| `pivot_table` | `pivot_table measures cost city day mean` |
| `rolling_mean` | `rolling_mean 3 2 4 8 10 14` |
| `save_data` | `save_data measures results.csv` |
| `time_series_analysis` | `time_series_analysis 1 4 2 6 3 8` |
| `unique_values` | `unique_values measures city` |

## Data transform

| Command | Example |
| --- | --- |
| `add_column` | `add_column measures tax 0.08` |
| `aggregate_data` | `aggregate_data measures mean` |
| `bin_data` | `bin_data measures units 2` |
| `drop_column` | `drop_column 1 2 4 6` |
| `drop_nulls` | `drop_nulls measures` |
| `fill_nulls` | `fill_nulls measures mean` |
| `filter_data` | `filter_data measures cost > 6` |
| `merge_data` | `merge_data [1,2] [3,4]` |
| `normalize_data` | `normalize_data measures` |
| `rename_column` | `rename_column measures cost price` |
| `sample_data` | `sample_data measures 2` |
| `select_columns` | `select_columns measures city cost` |
| `sort_data` | `sort_data measures cost false` |

## Geometry

| Command | Example |
| --- | --- |
| `area_circle` | `area_circle 5` |
| `area_rectangle` | `area_rectangle 6 4` |
| `area_regular_polygon` | `area_regular_polygon 6 2` |
| `area_square` | `area_square 5` |
| `area_triangle` | `area_triangle 6 4` |
| `area_triangle_heron` | `area_triangle_heron 3 4 5` |
| `circumference` | `circumference 5` |
| `distance` | `distance 1 1 4 5` |
| `distance3d` | `distance3d 0 0 0 3 4 12` |
| `perimeter_rectangle` | `perimeter_rectangle 6 4` |
| `pythagorean` | `pythagorean 3 4` |
| `pythagorean_side` | `pythagorean_side 5 3` |
| `surface_area_sphere` | `surface_area_sphere 5` |
| `volume_cylinder` | `volume_cylinder 6 4` |
| `volume_sphere` | `volume_sphere 5` |

## Integration

| Command | Example |
| --- | --- |
| `export_funcs` | `export_funcs functions.json` |
| `export_session` | `export_session session.json` |
| `export_vars` | `export_vars variables.json` |
| `import_funcs` | `import_funcs functions.json` |
| `import_session` | `import_session session.json` |
| `import_vars` | `import_vars variables.json` |

## Matrix

| Command | Example |
| --- | --- |
| `det` | `det 2 2 1 1 2` |
| `diagonal` | `diagonal 2 4 6` |
| `eigenvalues` | `eigenvalues 2 2 1 1 2` |
| `eigenvectors` | `eigenvectors 2 2 1 1 2` |
| `identity` | `identity 3` |
| `inverse` | `inverse 2 2 1 1 2` |
| `madd` | `madd 2 2 1 2 3 4 5 6 7 8` |
| `matrix` | `matrix 2 2 1 2 3 4` |
| `matrix_multiply` | `matrix_multiply 2 2 1 2 3 4 2 1 5 6` |
| `mmul` | `mmul 2 2 1 2 3 4 2 1 5 6` |
| `ones` | `ones 2 3` |
| `rank` | `rank 2 2 1 2 2 4` |
| `trace` | `trace 2 2 1 1 2` |
| `transpose` | `transpose 2 3 1 2 3 4 5 6` |
| `zeros` | `zeros 2 3` |

## Number theory

| Command | Example |
| --- | --- |
| `bell_number` | `bell_number 8` |
| `binomial` | `binomial 6 2` |
| `catalan` | `catalan 8` |
| `combinations` | `combinations 6 2` |
| `digit_sum` | `digit_sum 12345` |
| `divisors` | `divisors 12` |
| `euler_phi` | `euler_phi 12` |
| `factorial` | `factorial 5` |
| `fibonacci` | `fibonacci 10` |
| `gcd` | `gcd 84 126` |
| `is_coprime` | `is_coprime 8 15` |
| `is_even` | `is_even 12` |
| `is_odd` | `is_odd 12` |
| `is_perfect_square` | `is_perfect_square 81` |
| `is_prime` | `is_prime 97` |
| `lcm` | `lcm 6 8` |
| `mobius` | `mobius 30` |
| `mod_inverse` | `mod_inverse 3 11` |
| `mod_power` | `mod_power 2 10 7` |
| `next_prime` | `next_prime 8` |
| `nth_prime` | `nth_prime 8` |
| `partition` | `partition 8` |
| `perfect_number` | `perfect_number 28` |
| `permutations` | `permutations 6 2` |
| `prime_count` | `prime_count 100` |
| `prime_factors` | `prime_factors 84` |
| `reverse_number` | `reverse_number 12345` |
| `stirling` | `stirling 6 2` |
| `totient` | `totient 12` |

## Scripting

| Command | Example |
| --- | --- |
| `clear_vars` | `clear_vars false` |
| `def` | `def double x = multiply $x 2` |
| `eval` | `eval 'set x 7; multiply $x 6'` |
| `funcs` | `funcs` |
| `get` | `get radius` |
| `persist` | `persist tax 0.08` |
| `run` | `run budget.mathcli` |
| `set` | `set radius 12` |
| `undef` | `undef double` |
| `unset` | `unset radius` |
| `vars` | `vars` |

## Statistics

| Command | Example |
| --- | --- |
| `correlation` | `correlation 3 1 2 3 2 4 6` |
| `count` | `count 2 4 4 6 9` |
| `covariance` | `covariance 3 1 2 3 2 4 6` |
| `geometric_mean` | `geometric_mean 2 4 4 6 9` |
| `harmonic_mean` | `harmonic_mean 2 4 4 6 9` |
| `iqr` | `iqr 2 4 4 6 9` |
| `kurtosis` | `kurtosis 2 4 4 6 9` |
| `linear_regression` | `linear_regression 3 1 2 3 2 4 6` |
| `max` | `max 2 4 4 6 9` |
| `mean` | `mean 2 4 4 6 9` |
| `median` | `median 2 4 4 6 9` |
| `min` | `min 2 4 4 6 9` |
| `mode` | `mode 2 4 4 6 9` |
| `normal_cdf` | `normal_cdf 1.96 0 1` |
| `normal_pdf` | `normal_pdf 0 0 1` |
| `percentile` | `percentile 90 2 4 7 9 12` |
| `pop_std_dev` | `pop_std_dev 2 4 4 6 9` |
| `pop_variance` | `pop_variance 2 4 4 6 9` |
| `product` | `product 2 4 4 6 9` |
| `quartiles` | `quartiles 2 4 4 6 9` |
| `range` | `range 2 4 4 6 9` |
| `skewness` | `skewness 2 4 4 6 9` |
| `std_dev` | `std_dev 2 4 4 6 9` |
| `stdev` | `stdev 2 4 4 6 9` |
| `sum` | `sum 2 4 4 6 9` |
| `ttest` | `ttest 10 7 9 10 11 14` |
| `variance` | `variance 2 4 4 6 9` |
| `zscore` | `zscore 7 2 4 6 8 10` |

## Trigonometry

| Command | Example |
| --- | --- |
| `acos` | `acos 0.5` |
| `acosh` | `acosh 2` |
| `asin` | `asin 0.5` |
| `asinh` | `asinh 0.5` |
| `atan` | `atan 0.5` |
| `atan2` | `atan2 1 1` |
| `atanh` | `atanh 0.5` |
| `cos` | `cos pi` |
| `cosh` | `cosh 0.5` |
| `sin` | `sin pi / 2` |
| `sinh` | `sinh 0.5` |
| `tan` | `tan pi / 4` |
| `tanh` | `tanh 0.5` |
| `to_degrees` | `to_degrees 1.5707963` |
| `to_radians` | `to_radians 90` |

## Visualization

| Command | Example |
| --- | --- |
| `plot` | `plot sin -6 6` |
| `plot_bar` | `plot_bar 1 4 2 6 3 8` |
| `plot_box` | `plot_box measures cost` |
| `plot_data` | `plot_data 1 4 2 6 3 8` |
| `plot_heatmap` | `plot_heatmap measures` |
| `plot_hist` | `plot_hist measures units 4` |
| `plot_line` | `plot_line 1 4 2 6 3 8` |
| `plot_scatter` | `plot_scatter measures units cost` |
