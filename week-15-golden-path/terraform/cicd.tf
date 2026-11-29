# The identity GITHUB uses. Separate from the app's identity on purpose:
# one may push images and change the app, the other may only pull. Collapsing
# them would let anything that can read the running app's token also publish
# to the registry.

data "azuread_client_config" "current" {}

resource "azuread_application" "ci" {
  display_name = "sp-gh-deploy-${local.suffix}"
  owners       = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "ci" {
  client_id = azuread_application.ci.client_id
  owners    = [data.azuread_client_config.current.object_id]
}

# No client secret. There is no `azuread_application_password` in this file
# and there is not meant to be: a federated credential is how a workflow
# proves who it is without holding anything.
#
# The subject is checked against GitHub's own token at login. GitHub defaults
# to IMMUTABLE subject claims, where the subject carries numeric owner and
# repo IDs rather than the documented `repo:owner/name` form -- week 07 lost
# an afternoon to AADSTS700213 and week 15 lost a run to it.
#
# deploy.sh BUILDS the subject from `gh api users/<owner> .id` and
# `gh api repos/<repo> .id` and passes it in. It does not infer: an earlier
# version asked whether a CUSTOM sub claim was configured, found none, and
# concluded the documented form applied. The default IS the immutable form,
# so the absence of a customisation proved nothing.
resource "azuread_application_federated_identity_credential" "branch" {
  application_id = azuread_application.ci.id
  display_name   = "github-${var.github_branch}"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject = var.federated_subject != "" ? var.federated_subject : (
    "repo:${var.github_repo}:ref:refs/heads/${var.github_branch}"
  )
}

# Push, but not pull-and-run, and not the subscription.
resource "azurerm_role_assignment" "ci_push" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPush"
  principal_id         = azuread_service_principal.ci.object_id
}

# Scoped to the ONE container app, not the resource group. The workflow's job
# is to change the image on this app; it has no business creating resources
# next to it, and a scope of "the resource group" would let it.
resource "azurerm_role_assignment" "ci_app" {
  scope                = azurerm_container_app.app.id
  role_definition_name = "Contributor"
  principal_id         = azuread_service_principal.ci.object_id
}
