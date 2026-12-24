#!/usr/bin/env ruby
# Три сценария. Первая публикация, повтор после сборки macOS, повтор только Pages.
require 'yaml'

jobs = YAML.load_file(File.expand_path('../.github/workflows/release.yml', __dir__)).fetch('jobs')
def action(job, name)
  job.fetch('steps').find { |step| step['uses']&.start_with?("actions/#{name}@") } || abort("Нет шага #{name}")
end

publish = jobs.fetch('publish')
pages = jobs.fetch('pages')
packages = publish.fetch('needs').flat_map do |job|
  jobs.fetch(job).fetch('steps').filter_map do |step|
    step.dig('with', 'name') if step['uses']&.start_with?('actions/upload-artifact@')
  end
end
abort('Пропущены клиенты Caelo') unless %w[macos-dmg deck-router].all? { |name| packages.include?(name) }
pattern = action(publish, 'download-artifact').fetch('with').fetch('pattern')
def attempt(name, number)
  name.gsub('${{ github.run_attempt }}', number.to_s)
end
manifests = action(publish, 'upload-artifact')
site = action(pages, 'upload-pages-artifact').fetch('with').fetch('name')
deploy = action(pages, 'deploy-pages').fetch('with').fetch('artifact_name')
old = %w[github-pages update-manifests]
[1, 2, 3].each do |n|
  if n <= 2
    built = n == 1 ? packages - ['macos-dmg'] : packages
    inputs = (built + old).select { |name| File.fnmatch?(pattern, name, File::FNM_EXTGLOB) }
    abort('Неверный набор входных файлов') unless inputs == built
    old << attempt(manifests.fetch('with').fetch('name'), n)
  end
  old << attempt(site, n)
  abort('Неоднозначный архив Pages') unless old.count(attempt(deploy, n)) == 1
end
abort('Имена архива повторились') unless old.uniq == old
output = publish.fetch('outputs').fetch('manifest_id')
abort('Потерян идентификатор манифеста') unless output == '${{ steps.' + manifests.fetch('id') + '.outputs.artifact-id }}'
download = action(pages, 'download-artifact').fetch('with')
abort('Нужен архив именно от publish') unless download['artifact-ids'] == '${{ needs.publish.outputs.manifest_id }}' && download['merge-multiple']
puts "Проверены пакеты (#{packages.size}) и три варианта публикации"
