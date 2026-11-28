## Opt-in bindings to the ordinary decision assembler. Each callback supplies
## pins into its own fragment store under an explicit read scope.
import ../core/runtime
import ./task_assembler
export ContextContributor, FragmentContribution, PinnedFragmentRequest,
       attachContributor, removeContributor
