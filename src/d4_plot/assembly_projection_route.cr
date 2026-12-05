module D4Plot
  # Configuration only. The model can describe a projected track without
  # depending on how chains are downloaded, indexed, or cached.
  record AssemblyProjectionRoute, view_genome : String, data_genome : String,
    view_to_data_url : String, data_to_view_url : String,
    chromosome_filter : Proc(String, Bool)? = nil
end
