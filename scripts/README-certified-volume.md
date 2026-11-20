# Certified hyperbolic volume from complete cone rays

`certified-volume.py` encloses curvature −1 volume by exact rational bounds.
It accepts finite, ideal and mixed rational Klein polytopes in every dimension
at least two, with a specified positive definite rational spatial metric.
Only the Python standard library is required. Runtime can grow rapidly with
dimension and requested accuracy; `--max-boxes` stops explicitly as incomplete.

From Magma, use a full-dimensional `HypPolt` and an exact rational tolerance:

```magma
SetColumns(0);
print volume_certificate_input(P, Rationals()!1/10);
```

Save that JSON string to a file (without Magma prompts or progress output),
then run from the repository root:

```sh
python3 magma/scripts/certified-volume.py input.json --max-boxes 100000
```

The intrinsic exports every complete primitive Lorentz ray and the actual
weighted metric. It does not invoke Python or infer missing curved boundary
rays. Alternatively supply exact Klein vertices:

```json
{
  "metric": [["1", "0"], ["0", "1"]],
  "vertices": [["0", "0"], ["1/2", "0"], ["0", "1/2"]],
  "tolerance": "1/20"
}
```

Supply exactly one of `vertices` or `rays`. Use integers or rational strings;
floating-point inputs are rejected. The hull must have full dimension and
lie in the closed Klein ball. The JSON result includes rational `lower`,
`upper`, `width`, the original tolerance, the truncation vertices and
inequalities, its positive margin, and the ideal-cap tail bound. Fractions
such as `123/456` remain exact strings. The final width includes every error
bound. A resource-limit exception returns no certified result.

The implementation follows the local proofs labelled `fhp:density`,
`fhp:cap-bound`, `fhp:truncation-certificate`, and `ftc74:adaptive` in
`latex/notes/notes.tex`. It enumerates supporting facets exactly, removes ideal
caps with proved rational tail bounds, and adaptively subdivides rational
boxes. It supplies a volume certificate, not a fast closed-form mixed-simplex
formula or a solver for an arbitrary curved halfspace clip.

Validation:

```sh
python3 magma/test/test-certified-volume.py
cd magma/test
magma -b test-polyhedra-volume-input.mag
```

The Python regression compares against independent rational angle-area bounds
for compact, mixed and ideal triangles, a transformed nondiagonal metric,
and a coarse three-dimensional ideal-octahedron certificate. The tests also
check invalid input and explicit resource exhaustion.
