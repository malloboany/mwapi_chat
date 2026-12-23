class ArtifactRevision {
  const ArtifactRevision(this.number, this.code, this.created);
  final int number;
  final String code;
  final int created;
}

class ArtifactRevisionStore {
  const ArtifactRevisionStore(this.load, this.save);
  final Future<List<ArtifactRevision>> Function() load;
  final Future<ArtifactRevision> Function(String code) save;
}

class PromptTemplate {
  const PromptTemplate(this.id, this.title, this.body);
  final int id;
  final String title;
  final String body;
}
