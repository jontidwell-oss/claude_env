# LiDAR QA Toolkit v1.7.1

## Fixed
- Fixed LASValidate integration so enabling the feature actually runs lasvalidate and writes reports.
- Added -LasValidatePath launcher parameter.
- Added console output showing LASValidate report locations.
- Added launcher integration regression test.

# LiDAR QA Toolkit v1.7.1

## Added
- Optional LAStools lasvalidate integration.
- Per-tile validation status and LASValidate_QA.csv.
- Raw validation reports and configurable executable path.

# LiDAR QA Toolkit v1.7.0

## Fixed
- Fixed PowerShell StrictMode collection unwrapping in AdvancedQa.psm1 when exactly one density value is returned.
- Made density statistics and outlier checks safe for zero, one, or many records.
- Added a single-tile regression test for density compliance/statistics.


## Added
- Optional 2-D Voronoi first-return density and spacing analysis.
- Configurable Python executable, sample-size limit, and deterministic random seed.
- Local Voronoi density statistics: mean, median, P05, and P95.
- Local Voronoi spacing statistics: mean, median, P05, and P95.
- Duplicate XY detection and reporting.
- Boundary-cell exclusion from local statistics.
- `Voronoi_QA.csv` output.
- Voronoi summary metrics in the project CSV, text report, and HTML report.
- Automated Voronoi helper test with dependency-aware skip behavior.

## Design
- Existing first-return density remains the primary project/tile density metric.
- Voronoi is a complementary local variability diagnostic.
- Voronoi analysis is disabled by default.
- Tiles larger than `VoronoiMaxPointsPerTile` are randomly sampled before Voronoi construction.
- The sample fraction is used to scale local Voronoi cell areas back to the estimated full first-return population.
