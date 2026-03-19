module psi

import core.psi.types

pub interface PsiTypedElement {
	get_type() types.Type
}
