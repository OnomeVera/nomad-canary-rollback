# Nomad Canary Rollback --- Week 1

## Project overview

This project demonstrates a controlled deployment pipeline for a small
Flask service. The longer-term goal is to deploy the service to
HashiCorp Nomad using canary deployments and automatic rollback when
health checks fail.

**Week 1 focuses on the application and image pipeline foundation:**

-   Build a small Flask application.
-   Expose a health endpoint that can report healthy or unhealthy
    status.
-   Package the application as a Docker image.
-   Add automated tests.
-   Configure GitHub Actions to test, build, and publish the image to
    GitHub Container Registry (GHCR).

> **Lab safety:** Run this project only in your own local lab or
> approved sandbox. Do not connect it to employer infrastructure,
> production services, or real company secrets.

## Week 1 scope and completion criteria

By the end of Week 1, the repository should contain:

-   A Flask application with `/` and `/health` endpoints.
-   A Dockerfile that runs the application with Gunicorn.
-   Automated tests for the application and health behaviour.
-   A GitHub Actions workflow that runs tests and builds the container
    image.
-   A successful image publication to GHCR after the workflow is
    configured with the required permissions.
-   Evidence of the test and image-build results.

Nomad deployment, canary promotion, Consul integration, automatic
rollback, and rollback timing experiments are later-week activities.
They are not claimed as completed by this Week 1 README.

## Repository layout

``` text
.
├── .github/
│   └── workflows/
│       └── ci.yml
├── app/
│   └── ...
├── tests/
│   └── ...
├── docs/
│   └── screenshots/
├── Dockerfile
├── requirements.txt
└── README.md
```

The exact filenames inside `app/` and `tests/` may differ depending on
the implementation. Keep the workflow path and README instructions
aligned with the files actually committed to the repository.

## Application behaviour

The Flask service is designed to expose:

  -----------------------------------------------------------------------
  Endpoint                            Expected behaviour
  ----------------------------------- -----------------------------------
  `/`                                 Returns a simple service response
                                      and the running application
                                      version.

  `/health`                           Returns HTTP `200` when the service
                                      is healthy.

  `/health`                           Returns HTTP `503` when the
                                      configured health status is
                                      unhealthy.
  -----------------------------------------------------------------------

The application uses these environment variables:

  -----------------------------------------------------------------------
  Variable                Purpose                 Example
  ----------------------- ----------------------- -----------------------
  `APP_VERSION`           Identifies the running  `1.0.0`
                          application version.    

  `HEALTH_STATUS`         Controls the health     `healthy` or
                          endpoint for the        `unhealthy`
                          rollback demonstration. 
  -----------------------------------------------------------------------

Use `healthy` for normal operation. The `unhealthy` value is a
deliberate test mode for later rollback exercises; do not use it for a
normal deployment.

## Run locally

Run these commands from the repository root in Ubuntu/WSL.

### 1. Create and activate a Python virtual environment

``` bash
python3 -m venv .venv
source .venv/bin/activate
```

If the virtual-environment command reports that `venv` or `ensurepip` is
unavailable, install the Ubuntu package and retry:

``` bash
sudo apt update
sudo apt install -y python3-venv
```

### 2. Install dependencies

``` bash
python -m pip install --upgrade pip
pip install -r requirements.txt
```

### 3. Start the Flask application

Use the Flask application import path that matches the actual module
created in `app/`. For example, if the application object is in
`app/main.py` and is named `app`:

``` bash
APP_VERSION=1.0.0 HEALTH_STATUS=healthy flask --app app.main run --host 0.0.0.0 --port 5000
```

Open a second terminal and check the endpoints:

``` bash
curl -i http://localhost:5000/
curl -i http://localhost:5000/health
```

The healthy health check should return HTTP `200`. Stop the local server
with `Ctrl+C` when finished.

> If your application module or Flask object has a different name,
> adjust the `flask --app` value to match your implementation.

## Run automated tests

Activate the virtual environment, then run:

``` bash
pytest -v
```

The tests should verify the normal service response and the health
endpoint's healthy and unhealthy behaviour. A successful test run should
finish with all tests passing and an exit code of `0`.

## Build and run the Docker image

Build the image from the repository root:

``` bash
docker build -t nomad-canary-demo:week1 .
```

Run it:

``` bash
docker run --rm -d \
  --name nomad-canary-demo \
  -p 5000:5000 \
  -e APP_VERSION=1.0.0 \
  -e HEALTH_STATUS=healthy \
  nomad-canary-demo:week1
```

Verify the service:

``` bash
curl -i http://localhost:5000/
curl -i http://localhost:5000/health
docker ps
```

The `/health` endpoint should return HTTP `200` in healthy mode. Stop
the container:

``` bash
docker stop nomad-canary-demo
```

To test the unhealthy response locally, start a separate container with
`HEALTH_STATUS=unhealthy` and confirm that `/health` returns HTTP `503`.
This is a controlled test, not a healthy deployment.

## GitHub Actions and GHCR

The Week 1 workflow should:

1.  Check out the repository.
2.  Set up the required Python version.
3.  Install dependencies.
4.  Run the automated tests.
5.  Build the Docker image.
6.  Log in to GitHub Container Registry using the workflow's
    `GITHUB_TOKEN`.
7.  Push the image to GHCR when the workflow is triggered for the
    intended branch (for example, `main`).

The workflow needs the appropriate repository permissions, including:

``` yaml
permissions:
  contents: read
  packages: write
```

Use the GitHub-provided `GITHUB_TOKEN`; do not place a personal access
token or password directly in the workflow file. Confirm that the
repository's Actions settings permit the workflow to access the required
token permissions.

The expected image name follows this pattern:

``` text
ghcr.io/OWNER/IMAGE_NAME:TAG
```

Replace `OWNER`, `IMAGE_NAME`, and `TAG` with the values configured by
the workflow. Image names in GHCR are typically lowercase.

### Verify the published package

After a successful workflow run:

1.  Open the repository on GitHub.
2.  Select the **Actions** tab and open the latest workflow run.
3.  Confirm that the test and image build/push steps succeeded.
4.  Open the repository owner's **Packages** page and confirm that the
    container package is present.
5.  Record the published image name and tag in your project notes.

Do not claim that an image was published until the GHCR package is
visible and the workflow logs show a successful push.

## Troubleshooting

  -----------------------------------------------------------------------
  Problem                             What to check
  ----------------------------------- -----------------------------------
  `pytest: command not found`         Activate `.venv` and install the
                                      requirements.

  Flask import or app-discovery error Check the module path and Flask
                                      object name used by `flask --app`.

  Port `5000` is already in use       Stop the other local service or map
                                      another host port, such as
                                      `-p 5001:5000`.

  Docker build cannot find a file     Run `docker build` from the
                                      repository root and confirm the
                                      Dockerfile and dependency files
                                      exist.

  GHCR push returns `denied`          Check `packages: write`, token
                                      permissions, package naming, and
                                      repository Actions settings.

  Health check returns `503`          Check that `HEALTH_STATUS=healthy`
                                      is set for the normal run.
  -----------------------------------------------------------------------

## Week 1 evidence checklist

Save genuine screenshots or logs in `docs/screenshots/`. Suggested
evidence:

-   [ ] Repository structure showing the Week 1 files.
-   [ ] Successful local `pytest -v` output.
-   [ ] Successful Docker image build.
-   [ ] Running container and successful `/health` response.
-   [ ] Successful GitHub Actions workflow run.
-   [ ] GHCR package page showing the published image and tag.

Do not create placeholder screenshots or report results that have not
been observed.

## Week 1 status

Update this section as you complete and verify each item:

  Deliverable                             Status
  --------------------------------------- ----------------------
  Flask application and endpoints         Pending verification
  Automated tests                         Pending verification
  Docker image build and local run        Pending verification
  GitHub Actions test/build workflow      Pending verification
  GHCR image publication                  Pending verification
  Evidence saved in `docs/screenshots/`   Pending verification

## Next stage

Week 2 will introduce the Nomad job specification, Consul service health
checks, canary deployment configuration, automatic reversion, and a
deployment-wait step. The Week 1 application and image pipeline are the
foundation for that work.
