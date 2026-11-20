import pathlib
import pytest


def pytest_configure(config):
    config.addinivalue_line("markers", "integration: requires --data-dir (real DATA/ files)")


def pytest_addoption(parser):
    parser.addoption(
        "--data-dir",
        default=None,
        help="Path to magma/DATA/ directory for integration tests",
    )


@pytest.fixture(scope="session")
def data_dir(request):
    d = request.config.getoption("--data-dir")
    if d is None:
        pytest.skip("pass --data-dir to run integration tests")
    return pathlib.Path(d)
