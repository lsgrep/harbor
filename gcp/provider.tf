provider "google" {
  project = var.project
  region  = var.region

  default_labels = {
    managed-by  = "terraform"
    environment = var.environment
  }
}

# Second Overlay project
provider "google" {
  alias   = "abiding_sunset"
  project = "abiding-sunset-457809-q0"
  region  = var.region

  default_labels = {
    managed-by  = "terraform"
    environment = var.environment
  }
}
