#!/usr/bin/env python3
"""Compute clipped 2-D Voronoi statistics for sampled first-return XY points."""
import argparse, csv, json, math, sys
import numpy as np
from scipy.spatial import Voronoi
from shapely.geometry import Polygon, box


def finite_polygons(vor, radius=None):
    if vor.points.shape[1] != 2:
        raise ValueError("Voronoi input must be 2-D")
    new_regions = []
    new_vertices = vor.vertices.tolist()
    center = vor.points.mean(axis=0)
    span = np.ptp(vor.points, axis=0)
    if radius is None:
        radius = max(float(span.max()), 1.0) * 4.0
    all_ridges = {}
    for (p1, p2), (v1, v2) in zip(vor.ridge_points, vor.ridge_vertices):
        all_ridges.setdefault(p1, []).append((p2, v1, v2))
        all_ridges.setdefault(p2, []).append((p1, v1, v2))
    for p1, region_index in enumerate(vor.point_region):
        vertices = vor.regions[region_index]
        if not vertices:
            new_regions.append([])
            continue
        if all(v >= 0 for v in vertices):
            new_regions.append(vertices)
            continue
        ridges = all_ridges[p1]
        new_region = [v for v in vertices if v >= 0]
        for p2, v1, v2 in ridges:
            if v2 < 0:
                v1, v2 = v2, v1
            if v1 >= 0:
                continue
            tangent = vor.points[p2] - vor.points[p1]
            norm = np.linalg.norm(tangent)
            if norm == 0:
                continue
            tangent = tangent / norm
            normal = np.array([-tangent[1], tangent[0]])
            midpoint = vor.points[[p1, p2]].mean(axis=0)
            direction = np.sign(np.dot(midpoint - center, normal)) * normal
            if np.allclose(direction, 0):
                direction = normal
            far_point = vor.vertices[v2] + direction * radius
            new_region.append(len(new_vertices))
            new_vertices.append(far_point.tolist())
        vs = np.asarray([new_vertices[v] for v in new_region])
        if len(vs) == 0:
            new_regions.append([])
            continue
        c = vs.mean(axis=0)
        angles = np.arctan2(vs[:, 1] - c[1], vs[:, 0] - c[0])
        new_region = np.asarray(new_region)[np.argsort(angles)].tolist()
        new_regions.append(new_region)
    return new_regions, np.asarray(new_vertices)


def read_points(path):
    pts = []
    with open(path, 'r', encoding='utf-8', errors='replace', newline='') as f:
        for row in csv.reader(f):
            if not row or len(row) < 2:
                continue
            try:
                x = float(row[0]); y = float(row[1])
                if math.isfinite(x) and math.isfinite(y):
                    pts.append((x, y))
            except ValueError:
                continue
    if not pts:
        raise ValueError('No valid XY points were found in the sample file.')
    arr = np.asarray(pts, dtype=float)
    # Voronoi cannot represent coincident XY locations. Keep one spatial location
    # and report the duplicate count so the caller can distinguish it.
    unique = np.unique(arr, axis=0)
    duplicates = int(arr.shape[0] - unique.shape[0])
    return unique, duplicates


def percentile(values, p):
    if len(values) == 0:
        return None
    return float(np.percentile(np.asarray(values, dtype=float), p))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--input', required=True)
    ap.add_argument('--minx', type=float, required=True)
    ap.add_argument('--miny', type=float, required=True)
    ap.add_argument('--maxx', type=float, required=True)
    ap.add_argument('--maxy', type=float, required=True)
    ap.add_argument('--first-return-count', type=int, required=True)
    ap.add_argument('--sample-fraction', type=float, required=True)
    ap.add_argument('--output-json', required=True)
    args = ap.parse_args()

    result = {
        'Success': False,
        'Message': '',
        'CellCount': 0,
        'InteriorCellCount': 0,
        'UniqueXYCount': 0,
        'DuplicateXYCount': 0,
        'SampleFraction': args.sample_fraction,
        'LocalDensityMean': None,
        'LocalDensityMedian': None,
        'LocalDensityP05': None,
        'LocalDensityP95': None,
        'SpacingMean': None,
        'SpacingMedian': None,
        'SpacingP05': None,
        'SpacingP95': None,
        'InteriorCellAreaMean': None,
        'InteriorCellAreaMedian': None,
        'AreaCoverage': None,
        'Method': '2D Voronoi first returns; cells clipped to LAS tile extent; boundary cells excluded from local statistics'
    }
    try:
        if args.maxx <= args.minx or args.maxy <= args.miny:
            raise ValueError('Invalid tile XY extent.')
        if args.first_return_count <= 0:
            raise ValueError('First-return count must be greater than zero.')
        if not (0 < args.sample_fraction <= 1):
            raise ValueError('Sample fraction must be > 0 and <= 1.')

        pts, dup = read_points(args.input)
        result['UniqueXYCount'] = int(len(pts))
        result['DuplicateXYCount'] = dup
        if len(pts) < 4:
            raise ValueError('At least 4 unique XY points are required for Voronoi calculation.')

        vor = Voronoi(pts)
        regions, vertices = finite_polygons(vor)
        extent = box(args.minx, args.miny, args.maxx, args.maxy)
        densities = []
        spacings = []
        areas = []
        all_areas = []
        for idx, region in enumerate(regions):
            if not region:
                continue
            try:
                poly = Polygon(vertices[region])
                if not poly.is_valid:
                    poly = poly.buffer(0)
                if poly.is_empty:
                    continue
                clipped = poly.intersection(extent)
                if clipped.is_empty:
                    continue
                area = float(clipped.area)
                if area <= 0:
                    continue
                all_areas.append(area)
                # A boundary-clipped cell is not used for local statistics because
                # its area is truncated by the tile edge.
                touches_edge = clipped.boundary.intersects(extent.boundary)
                if touches_edge:
                    continue
                # Correct the sampled Voronoi cell area back to the estimated
                # full first-return population density.
                local_density = 1.0 / (args.sample_fraction * area)
                local_spacing = math.sqrt(args.sample_fraction * area)
                densities.append(local_density)
                spacings.append(local_spacing)
                areas.append(area)
            except Exception:
                continue

        if not densities:
            raise ValueError('No interior Voronoi cells were available for statistics.')

        result['CellCount'] = int(len(all_areas))
        result['InteriorCellCount'] = int(len(densities))
        result['LocalDensityMean'] = float(np.mean(densities))
        result['LocalDensityMedian'] = percentile(densities, 50)
        result['LocalDensityP05'] = percentile(densities, 5)
        result['LocalDensityP95'] = percentile(densities, 95)
        result['SpacingMean'] = float(np.mean(spacings))
        result['SpacingMedian'] = percentile(spacings, 50)
        result['SpacingP05'] = percentile(spacings, 5)
        result['SpacingP95'] = percentile(spacings, 95)
        result['InteriorCellAreaMean'] = float(np.mean(areas))
        result['InteriorCellAreaMedian'] = percentile(areas, 50)
        result['AreaCoverage'] = float(sum(all_areas))
        result['Success'] = True
        result['Message'] = 'Voronoi calculation completed.'
    except Exception as exc:
        result['Message'] = str(exc)
    finally:
        with open(args.output_json, 'w', encoding='utf-8') as f:
            json.dump(result, f, indent=2)
    return 0 if result['Success'] else 1


if __name__ == '__main__':
    sys.exit(main())
