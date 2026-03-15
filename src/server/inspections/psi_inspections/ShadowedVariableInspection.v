module psi_inspections

import analyzer.psi
import server.inspections

// ShadowedVariableInspection is reserved for future use.
// V's compiler already prevents `:=` redeclaration within the same function
// scope (including nested blocks, for bodies, if bodies, and closures over
// captured variables). There is no syntactically valid pattern in current V
// where silent variable shadowing can occur that this inspection could flag
// without duplicating a compiler error.
pub struct ShadowedVariableInspection {}

pub fn (mut _ ShadowedVariableInspection) process(_ &psi.PsiFile) []inspections.Report {
	return []
}
